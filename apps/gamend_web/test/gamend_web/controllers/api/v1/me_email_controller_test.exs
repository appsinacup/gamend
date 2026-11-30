defmodule GamendWeb.Api.V1.MeEmailControllerTest do
  use GamendWeb.ConnCase

  alias Gamend.Accounts
  alias Gamend.Accounts.LoginLockouts
  alias Gamend.AccountsFixtures
  alias GamendWeb.Auth.Guardian

  defp authed(user) do
    {:ok, token, _} = Guardian.encode_and_sign(user)
    put_req_header(build_conn(), "authorization", "Bearer " <> token)
  end

  defp ask(user, params), do: post(authed(user), "/api/v1/me/email", params)
  defp confirm(user, code), do: post(authed(user), "/api/v1/me/email/confirm", %{code: code})

  # The six digits the change email carries, and the link beside them.
  defp change_email(address) do
    assert_received {:email, %Swoosh.Email{to: [{_, ^address}], text_body: body}}
    [_, code] = Regex.run(~r/^\s*(\d{6})\s*$/m, body)
    assert body =~ "/users/settings/confirm_email/"
    code
  end

  defp wrong(code), do: if(code == "123456", do: "654321", else: "123456")

  describe "POST /api/v1/me/email" do
    test "the code emailed to the new address changes it, once, with a new session" do
      user = AccountsFixtures.user_fixture()
      address = "moved-#{System.unique_integer([:positive])}@example.com"

      assert json_response(ask(user, %{email: address}), 200) == %{"ok" => true}
      code = change_email(address)

      assert %{"data" => %{"access_token" => access, "refresh_token" => _, "user_id" => id}} =
               json_response(
                 confirm(user, " #{String.slice(code, 0, 3)}-#{String.slice(code, 3, 3)}"),
                 200
               )

      assert id == user.id
      changed = Accounts.get_user!(user.id)
      assert changed.email == address
      assert changed.confirmed_at

      # The old tokens are revoked; the answered one works.
      assert json_response(get(authed(user), "/api/v1/me"), 401)

      assert json_response(
               build_conn()
               |> put_req_header("authorization", "Bearer " <> access)
               |> get("/api/v1/me"),
               200
             )["data"]["email"] == address

      assert json_response(confirm(changed, code), 422)["error"] == "wrong_code"
    end

    test "a guest adds its first address, and is a confirmed account after it" do
      {:ok, guest} = Accounts.find_or_create_from_device("device-#{System.unique_integer()}")
      assert guest.email == nil
      address = "guest-#{System.unique_integer([:positive])}@example.com"

      assert json_response(ask(guest, %{email: address}), 200) == %{"ok" => true}
      code = change_email(address)

      assert json_response(confirm(guest, code), 200)["data"]["user_id"] == guest.id
      added = Accounts.get_user!(guest.id)
      assert added.email == address
      assert added.confirmed_at
    end

    test "an account with a password sends it" do
      user = AccountsFixtures.user_fixture() |> AccountsFixtures.set_password()
      address = "pw-#{System.unique_integer([:positive])}@example.com"

      assert json_response(ask(user, %{email: address}), 401)["error"] ==
               "invalid_current_password"

      refute_received {:email, _}

      params = %{email: address, current_password: AccountsFixtures.valid_user_password()}
      assert json_response(ask(user, params), 200) == %{"ok" => true}
      assert change_email(address)
    end

    test "another account's address answers the same and sends nothing" do
      user = AccountsFixtures.user_fixture()
      other = AccountsFixtures.user_fixture()

      assert json_response(ask(user, %{email: other.email}), 200) == %{"ok" => true}
      refute_received {:email, _}
    end

    test "a bad address and the account's own are 422" do
      user = AccountsFixtures.user_fixture()

      assert json_response(ask(user, %{email: "not an address"}), 422)["error"] ==
               "validation_failed"

      assert json_response(ask(user, %{email: user.email}), 422)["error"] == "validation_failed"
    end

    test "a second ask within a minute sends nothing, and the first code still works" do
      user = AccountsFixtures.user_fixture()
      address = "twice-#{System.unique_integer([:positive])}@example.com"

      assert json_response(ask(user, %{email: address}), 200)
      code = change_email(address)
      assert json_response(ask(user, %{email: address}), 200)
      refute_received {:email, _}

      assert json_response(confirm(user, code), 200)
    end

    test "the site's link of the same ask changes the address too" do
      user = AccountsFixtures.user_fixture()
      address = "link-#{System.unique_integer([:positive])}@example.com"

      assert json_response(ask(user, %{email: address}), 200)
      assert_received {:email, %Swoosh.Email{text_body: body}}
      [_, token] = Regex.run(~r{/users/settings/confirm_email/([A-Za-z0-9_-]+)}, body)

      assert {:ok, changed} = Accounts.update_user_email(user, token)
      assert changed.email == address
      # The code went with the link.
      assert json_response(confirm(changed, "000000"), 422)["error"] == "wrong_code"
    end
  end

  describe "POST /api/v1/me/email/confirm" do
    test "a wrong code is 422 wrong_code, and none asked for too" do
      user = AccountsFixtures.user_fixture()
      assert json_response(confirm(user, "123456"), 422)["error"] == "wrong_code"

      address = "wrong-#{System.unique_integer([:positive])}@example.com"
      assert json_response(ask(user, %{email: address}), 200)
      code = change_email(address)

      assert json_response(confirm(user, wrong(code)), 422)["error"] == "wrong_code"
      assert Accounts.get_user!(user.id).email == user.email
    end

    test "the wrong code that locks the address voids the code" do
      accounts = Application.get_env(:gamend_core, Gamend.Accounts, [])
      on_exit(fn -> Application.put_env(:gamend_core, Gamend.Accounts, accounts) end)

      Application.put_env(
        :gamend_core,
        Gamend.Accounts,
        Keyword.put(accounts, :lockout_attempts, 2)
      )

      user = AccountsFixtures.user_fixture()
      address = "lock-#{System.unique_integer([:positive])}@example.com"
      assert json_response(ask(user, %{email: address}), 200)
      code = change_email(address)

      assert json_response(confirm(user, wrong(code)), 422)["error"] == "wrong_code"
      locked = confirm(user, wrong(code))
      assert json_response(locked, 429)["error"] == "account_locked"
      assert get_resp_header(locked, "retry-after") != []

      LoginLockouts.clear(address)
      assert json_response(confirm(user, code), 422)["error"] == "wrong_code"
    end
  end
end
