defmodule GamendWeb.PasswordRulesTest do
  # Not async: the setting and the hooks module are the whole application's.
  use GamendWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Gamend.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Gamend.Accounts
  alias Gamend.Accounts.User
  alias Gamend.SettingsHelpers
  alias GamendWeb.Auth.Guardian

  defmodule DigitHooks do
    use Gamend.TestSupport.NoopHooks

    @impl true
    def validate_password(password) do
      send(:password_rules_test, {:asked, password})
      if password =~ ~r/[0-9]/, do: :ok, else: {:error, "needs a digit"}
    end
  end

  defmodule RaisingHooks do
    use Gamend.TestSupport.NoopHooks

    # A BIF's frame carries its arguments, and so does this message.
    @impl true
    def validate_password("message " <> _ = password), do: raise("bad password #{password}")
    def validate_password("throw " <> _ = password), do: throw(password)
    def validate_password("answer " <> _ = password), do: {:ok, password}
    def validate_password(password), do: String.to_integer(password)
  end

  setup do
    hooks = Application.get_env(:gamend_core, :hooks_module)

    on_exit(fn ->
      Application.put_env(:gamend_core, :hooks_module, hooks)
      SettingsHelpers.delete(:gamend_core, User, :password_ascii_only)
    end)

    Process.register(self(), :password_rules_test)
    %{user: user_fixture()}
  end

  defp ascii_only, do: SettingsHelpers.put(:gamend_core, User, :password_ascii_only, true)
  defp hooks(module), do: Application.put_env(:gamend_core, :hooks_module, module)

  defp change_in_settings(conn, user, password) do
    {:ok, lv, _html} = conn |> log_in_user(user) |> live(~p"/users/settings")

    lv
    |> element("#password_form")
    |> render_change(%{"user" => %{"password" => password}})
  end

  test "the settings page says which characters an ASCII password takes", %{
    conn: conn,
    user: user
  } do
    ascii_only()

    assert change_in_settings(conn, user, "contraseña") =~
             "English letters, digits, spaces and symbols only"
  end

  # Every way to set a password, under both rules at once: what core refuses
  # and what the plugin refuses, then one both accept.
  describe "with the ASCII setting and the hook on" do
    setup do
      ascii_only()
      hooks(DigitHooks)
    end

    @ascii "English letters, digits, spaces and symbols only"
    @refusals [{"contraseña 1", @ascii}, {"no digits here", "needs a digit"}]
    @accepted "1 digit here"

    test "POST /register/confirm" do
      email = "rules-#{System.unique_integer([:positive])}@example.com"
      assert json_response(post(build_conn(), "/api/v1/register", %{email: email}), 201)
      refused_then_accepted("/api/v1/register/confirm", email, emailed_code(email))
    end

    test "POST /password/reset/confirm", %{user: user} do
      assert json_response(
               post(build_conn(), "/api/v1/password/reset", %{email: user.email}),
               200
             )

      refused_then_accepted(
        "/api/v1/password/reset/confirm",
        user.email,
        emailed_code(user.email)
      )
    end

    test "PATCH /me/password", %{user: user} do
      {:ok, token, _} = Guardian.encode_and_sign(user)

      change = fn password ->
        build_conn()
        |> put_req_header("authorization", "Bearer " <> token)
        |> patch("/api/v1/me/password", %{
          password: password,
          current_password: valid_user_password()
        })
      end

      for {password, message} <- @refusals do
        assert json_response(change.(password), 422)["errors"]["password"] == [message]
      end

      assert json_response(change.(@accepted), 200)
      assert Accounts.get_user_by_email_and_password(user.email, @accepted)
    end

    test "POST /users/update_password, as the settings form sends it", %{conn: conn, user: user} do
      conn = log_in_user(conn, user)
      change = &post(conn, ~p"/users/update_password", %{"user" => &1})

      for {password, message} <- [{"short", "should be at least 8 character(s)"} | @refusals] do
        refused = change.(%{"email" => user.email, "password" => password})

        assert redirected_to(refused) == ~p"/users/settings"
        assert Phoenix.Flash.get(refused.assigns.flash, :error) == message
      end

      changed = change.(%{"email" => user.email, "password" => @accepted})
      assert Phoenix.Flash.get(changed.assigns.flash, :info) == "Success."
      assert Accounts.get_user_by_email_and_password(user.email, @accepted)
    end

    defp emailed_code(email) do
      assert %{success: _} = Oban.drain_queue(queue: :mailers)
      assert_received {:email, %Swoosh.Email{to: [{_, ^email}], text_body: body}}
      [_, code] = Regex.run(~r/^\s*(\d{6})\s*$/m, body)
      code
    end

    # A refusal spends nothing: the same code still works.
    defp refused_then_accepted(path, email, code) do
      for {password, message} <- @refusals do
        refused = post(build_conn(), path, %{email: email, code: code, password: password})
        assert json_response(refused, 422)["errors"]["password"] == [message]
      end

      accepted = post(build_conn(), path, %{email: email, code: code, password: @accepted})
      assert %{"data" => %{"access_token" => _}} = json_response(accepted, 200)

      login = post(build_conn(), "/api/v1/login", %{email: email, password: @accepted})
      assert json_response(login, 200)
    end
  end

  describe "the validate_password hook" do
    test "accepts anything with no plugin, and no client can call it" do
      assert Gamend.Hooks.internal_call(:validate_password, ["anything"]) == {:ok, :ok}
      assert MapSet.member?(Gamend.Hooks.internal_hooks(), :validate_password)
    end

    test "refuses with its own message, on the page and at the write", %{conn: conn, user: user} do
      hooks(DigitHooks)

      assert change_in_settings(conn, user, "no digits here") =~ "needs a digit"

      assert {:error, changeset} =
               Accounts.update_user_password(user, %{password: "no digits here"})

      assert {"needs a digit", _} = changeset.errors[:password]

      assert {:ok, _} = Accounts.update_user_password(user, %{password: "1 digit here"})
      assert Accounts.get_user_by_email_and_password(user.email, "1 digit here")
    end

    test "adds to core's rules and is not asked about a password they refuse", %{user: user} do
      hooks(DigitHooks)
      ascii_only()

      assert {:error, _} = Accounts.update_user_password(user, %{password: "1"})
      assert {:error, _} = Accounts.update_user_password(user, %{password: "contraseña 1"})
      refute_received {:asked, _}
    end

    test "is not asked at sign-in", %{user: user} do
      {:ok, _} = Accounts.update_user_password(user, %{password: "no digits here"})
      hooks(DigitHooks)

      assert Accounts.get_user_by_email_and_password(user.email, "no digits here")
      refute_received {:asked, _}
    end

    test "one that fails refuses nothing and never logs the password", %{user: user} do
      hooks(RaisingHooks)

      for password <- ["s3cret-phrase", "message s3cret", "throw s3cret", "answer s3cret"] do
        log =
          capture_log(fn ->
            assert {:ok, _} = Accounts.update_user_password(user, %{password: password})
          end)

        assert log =~ "validate_password"
        refute log =~ "s3cret"
      end
    end
  end
end
