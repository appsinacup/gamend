defmodule Gamend.Accounts.PlantedCredentialsTest do
  # Somebody holding an account at an address that is not theirs must have no
  # way in left once its owner claims it by the inbox.
  use Gamend.DataCase

  import Gamend.AccountsFixtures

  alias Gamend.Accounts
  alias Gamend.Accounts.User
  alias Gamend.Accounts.UserToken

  defp unconfirmed_with_device do
    unconfirmed_user_fixture()
    |> Ecto.Changeset.change(device_id: "planted-#{System.unique_integer([:positive])}")
    |> Repo.update!()
  end

  defp facebook(email, verified) do
    %{facebook_id: "fb-#{System.unique_integer([:positive])}", email: email}
    |> then(&if verified == nil, do: &1, else: Map.put(&1, :email_verified, verified))
  end

  describe "an address the provider does not vouch for" do
    test "is not stored on a new account" do
      for verified <- [false, nil] do
        email = unique_user_email()
        assert {:ok, user} = Accounts.find_or_create_from_facebook(facebook(email, verified))
        assert user.email == nil
        assert Accounts.get_user_by_email(email) == nil
      end
    end

    test "is not added to an account without one" do
      attrs = facebook(unique_user_email(), false)
      {:ok, user} = Accounts.find_or_create_from_facebook(attrs)
      assert {:ok, again} = Accounts.find_or_create_from_facebook(attrs)
      assert again.id == user.id
      assert again.email == nil
    end

    test "a vouched one still is" do
      email = unique_user_email()

      assert {:ok, %{email: ^email}} =
               Accounts.find_or_create_from_facebook(facebook(email, true))
    end
  end

  describe "linking to an account with an unproven address" do
    test "is refused, unless the provider vouches for that address" do
      user = unconfirmed_user_fixture()

      link =
        &Accounts.link_account(user, &1, :facebook_id, fn u, a ->
          User.facebook_oauth_changeset(u, a)
        end)

      assert link.(facebook("else@example.com", true)) == {:error, :email_not_confirmed}
      assert link.(facebook(user.email, false)) == {:error, :email_not_confirmed}
      assert Accounts.link_device_id(user, "device-1234") == {:error, :email_not_confirmed}
      refute Repo.reload!(user).confirmed_at

      assert {:ok, linked} = link.(facebook(String.upcase(user.email), true))
      assert linked.confirmed_at
    end
  end

  describe "claiming an account by its inbox drops a planted device id" do
    test "a magic link" do
      user = unconfirmed_with_device()
      {token, _} = generate_user_magic_link_token(user)
      assert {:ok, _} = Accounts.login_user_by_magic_link(token)
      assert Repo.reload!(user).device_id == nil
    end

    test "a confirmation link" do
      user = unconfirmed_with_device()
      {token, row} = UserToken.build_email_token(user, "confirm")
      Repo.insert!(row)
      assert {:ok, _} = Accounts.confirm_user_by_token(token)
      assert Repo.reload!(user).device_id == nil
    end

    test "a confirmation code, which sets the password" do
      user = unconfirmed_with_device()
      {code, row} = UserToken.build_confirm_code_token(user)
      Repo.insert!(row)
      assert {:ok, _} = Accounts.confirm_user_by_code(user.email, code, valid_user_password())
      claimed = Repo.reload!(user)
      assert claimed.device_id == nil
      assert claimed.confirmed_at
      assert Accounts.get_user_by_email_and_password(user.email, valid_user_password())
    end
  end

  test "a guest who proves its first address from its own session keeps its device" do
    device_id = "device-#{System.unique_integer([:positive])}"
    {:ok, guest} = Accounts.find_or_create_from_device(device_id)
    address = unique_user_email()
    test = self()

    defmodule ChangeInbox do
      def deliver_update_email_instructions(_user, _url, code),
        do: send(Application.get_env(:gamend_core, :change_inbox), {:code, code})
    end

    Application.put_env(:gamend_core, :change_inbox, test)
    on_exit(fn -> Application.delete_env(:gamend_core, :change_inbox) end)

    :ok = Accounts.request_user_email_change(guest, %{"email" => address}, & &1, ChangeInbox)
    assert_received {:code, code}
    assert {:ok, _} = Accounts.update_user_email_by_code(guest, code)
    assert %{email: ^address, device_id: ^device_id} = Repo.reload!(guest)
  end
end
