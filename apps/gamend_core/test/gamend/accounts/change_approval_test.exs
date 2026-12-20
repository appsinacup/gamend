defmodule Gamend.Accounts.ChangeApprovalTest do
  use Gamend.DataCase, async: false

  alias Gamend.Accounts
  alias Gamend.AccountsFixtures
  alias Gamend.SettingsHelpers

  setup do
    on_exit(fn -> SettingsHelpers.delete(:gamend_core, Accounts, :require_email_verification) end)
    %{user: AccountsFixtures.user_fixture()}
  end

  defp codes(on?),
    do: SettingsHelpers.put(:gamend_core, Accounts, :require_email_verification, on?)

  defp signed_in(user, minutes_ago),
    do: %{user | authenticated_at: DateTime.add(DateTime.utc_now(:second), -minutes_ago, :minute)}

  defp emailed_code(%{email: address}) do
    assert_received {:email, %Swoosh.Email{to: [{_, ^address}], text_body: body}}
    [_, code] = Regex.run(~r/^\s*(\d{6})\s*$/m, body)
    code
  end

  test "with no code to ask for, it takes a recent sign-in", %{user: user} do
    codes(false)

    for ask <- [&Accounts.approve_account_change/2, &Accounts.check_account_change/2] do
      assert ask.(signed_in(user, 1), nil) == :ok
      assert ask.(signed_in(user, 60), nil) == {:error, :recent_sign_in_required}
      assert ask.(%{user | authenticated_at: nil}, nil) == {:error, :recent_sign_in_required}
    end
  end

  test "the emailed code stands in for a recent sign-in, never the other way", %{user: user} do
    codes(true)

    assert Accounts.approve_account_change(signed_in(user, 1), nil) ==
             {:error, :email_code_required}

    old = signed_in(user, 60 * 24)
    :ok = Accounts.request_email_code(user)
    code = emailed_code(user)

    assert Accounts.check_account_change(old, code) == :ok
    assert Accounts.approve_account_change(old, code) == :ok
    assert Accounts.approve_account_change(old, code) == {:error, :wrong_code}
  end

  test "an address nobody confirmed signs nobody in, so it is asked for nothing" do
    user = AccountsFixtures.unconfirmed_user_fixture()

    for on? <- [false, true] do
      codes(on?)
      assert Accounts.approve_account_change(signed_in(user, 60), nil) == :ok
    end

    # A provider does sign them in again.
    user |> Ecto.Changeset.change(discord_id: "d1") |> Gamend.Repo.update!()

    assert Accounts.approve_account_change(signed_in(user, 60), nil) ==
             {:error, :recent_sign_in_required}
  end

  test "a guest has neither" do
    {:ok, guest} = Accounts.find_or_create_from_device("device-#{System.unique_integer()}")
    for on? <- [false, true], do: codes(on?) && assert_guest_passes(guest)
  end

  defp assert_guest_passes(guest),
    do: assert(Accounts.approve_account_change(signed_in(guest, 60 * 24), nil) == :ok)
end
