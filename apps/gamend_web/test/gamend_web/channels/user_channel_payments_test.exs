defmodule GamendWeb.UserChannelPaymentsTest do
  use ExUnit.Case
  import Phoenix.ChannelTest

  alias Gamend.AccountsFixtures
  alias Gamend.Payments
  alias GamendWeb.Auth.Guardian

  setup tags do
    Gamend.DataCase.setup_sandbox(tags)
    :ok
  end

  @endpoint GamendWeb.Endpoint

  defp join(user) do
    {:ok, token, _claims} = Guardian.encode_and_sign(user)
    {:ok, socket} = connect(GamendWeb.UserSocket, %{"token" => token})
    {:ok, _, socket} = subscribe_and_join(socket, "user:#{user.id}", %{})
    assert_push "updated", _user
    socket
  end

  test "an entitlement granted arrives live, as the entitlements page lists it" do
    user = AccountsFixtures.user_fixture()
    _socket = join(user)

    {:ok, entitlement} = Payments.grant_entitlement(user.id, "pro_live")

    assert_push "entitlement_changed", pushed
    assert pushed.id == entitlement.id
    assert pushed.key == "pro_live"
    assert pushed.status == entitlement.status
  end

  test "a purchase's change arrives live" do
    user = AccountsFixtures.user_fixture()
    socket = join(user)

    purchase = %Payments.Purchase{
      id: Gamend.UUIDv7.generate(),
      user_id: user.id,
      provider: "stripe",
      status: "fulfilled",
      quantity: 1
    }

    send(socket.channel_pid, {:purchase_updated, purchase})

    assert_push "purchase_updated", pushed
    assert pushed.id == purchase.id
    assert pushed.status == "fulfilled"
    assert pushed.provider == "stripe"
  end
end
