defmodule Gamend.Accounts.EmailCodeTest do
  use Gamend.DataCase

  import Ecto.Query
  import Gamend.AccountsFixtures

  alias Gamend.Accounts
  alias Gamend.Accounts.User
  alias Gamend.Accounts.UserToken
  alias Gamend.SettingsHelpers

  defmodule Inbox do
    def deliver_verify_code(user, code), do: send(self(), {:code, user.email, code})
  end

  setup do
    SettingsHelpers.put(:gamend_core, Accounts, :require_email_verification, true)

    on_exit(fn ->
      SettingsHelpers.delete(:gamend_core, Accounts, :require_email_verification)
    end)

    user = user_fixture()
    on_exit(fn -> Accounts.LoginLockouts.clear(user.email) end)
    %{user: user}
  end

  defp code(user) do
    :ok = Accounts.request_email_code(user, Inbox)
    email = user.email
    assert_received {:code, ^email, code}
    code
  end

  defp wrong(code), do: if(code == "123456", do: "654321", else: "123456")

  defp age(user, seconds) do
    from(t in UserToken, where: t.user_id == ^user.id and t.context == "verify_code")
    |> Repo.update_all(set: [inserted_at: DateTime.add(DateTime.utc_now(:second), -seconds)])
  end

  test "off, nothing is asked", %{user: user} do
    SettingsHelpers.put(:gamend_core, Accounts, :require_email_verification, false)
    refute Accounts.email_code_required?(user)
    assert Accounts.verify_email_code(user, nil) == :ok
    assert Accounts.verify_email_code(user, "000000") == :ok
  end

  test "a code approves one change", %{user: user} do
    assert Accounts.email_code_required?(user)
    assert Accounts.verify_email_code(user, nil) == {:error, :email_code_required}
    assert Accounts.verify_email_code(user, " ") == {:error, :email_code_required}

    code = code(user)
    spaced = " #{String.slice(code, 0, 3)}-#{String.slice(code, 3, 3)}"
    assert Accounts.verify_email_code(user, spaced) == :ok
    assert Accounts.verify_email_code(user, code) == {:error, :wrong_code}
  end

  test "one email a minute, and the newest code only", %{user: user} do
    first = code(user)
    assert Accounts.request_email_code(user, Inbox) == :ok
    refute_received {:code, _, _}

    age(user, 61)
    second = code(user)

    if first != second,
      do: assert(Accounts.verify_email_code(user, first) == {:error, :wrong_code})

    assert Accounts.verify_email_code(user, second) == :ok
  end

  test "a code expires, and is not good for another account or address", %{user: user} do
    code = code(user)
    other = user_fixture()
    assert Accounts.verify_email_code(other, code) == {:error, :wrong_code}

    Repo.update_all(from(u in User, where: u.id == ^user.id), set: [email: "moved@example.com"])
    assert Accounts.verify_email_code(user, code) == {:error, :wrong_code}
    Repo.update_all(from(u in User, where: u.id == ^user.id), set: [email: user.email])

    age(user, UserToken.magic_link_validity_in_minutes() * 60 + 1)
    assert Accounts.verify_email_code(user, code) == {:error, :wrong_code}
  end

  test "a sign-in code does not approve a change, nor the other way round", %{user: user} do
    {login_code, token} = UserToken.build_confirm_code_token(user)
    Repo.insert!(token)
    assert Accounts.verify_email_code(user, login_code) == {:error, :wrong_code}

    code = code(user)

    if code != login_code,
      do: assert({:error, _} = Accounts.login_user_by_code(user.email, code))
  end

  test "failures lock the address and void the code", %{user: user} do
    attempts = Gamend.Settings.get(Accounts, :lockout_attempts)
    code = code(user)

    for _ <- 2..attempts//1,
        do: assert(Accounts.verify_email_code(user, wrong(code)) == {:error, :wrong_code})

    assert {:error, {:locked, seconds}} = Accounts.verify_email_code(user, wrong(code))
    assert seconds > 0
    assert {:error, {:locked, _}} = Accounts.verify_email_code(user, code)
    assert {:error, {:locked, _}} = Accounts.request_email_code(user, Inbox)

    Accounts.LoginLockouts.clear(user.email)
    assert Accounts.verify_email_code(user, code) == {:error, :wrong_code}
  end

  test "with the lockout off, a wrong code voids it and buys no new email", %{user: user} do
    SettingsHelpers.put(:gamend_core, Accounts, :lockout_attempts, 0)
    on_exit(fn -> SettingsHelpers.delete(:gamend_core, Accounts, :lockout_attempts) end)

    code = code(user)
    assert Accounts.verify_email_code(user, wrong(code)) == {:error, :wrong_code}
    assert Accounts.verify_email_code(user, code) == {:error, :wrong_code}
    assert Accounts.request_email_code(user, Inbox) == :ok
    refute_received {:code, _, _}
  end

  test "an account with no confirmed address is not asked" do
    {:ok, guest} =
      Accounts.find_or_create_from_device("device-#{System.unique_integer([:positive])}")

    unconfirmed = unconfirmed_user_fixture()

    for user <- [guest, unconfirmed] do
      refute Accounts.email_code_required?(user)
      assert Accounts.verify_email_code(user, nil) == :ok
      assert Accounts.request_email_code(user, Inbox) == {:error, :email_not_confirmed}
    end
  end

  test "the row decides, not a struct read before the address was added", %{user: user} do
    stale = %{user | email: nil, confirmed_at: nil}
    assert Accounts.verify_email_code(stale, nil) == {:error, :email_code_required}
  end
end
