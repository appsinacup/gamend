defmodule GamendWeb.SocketLimitPolicyTest do
  @moduledoc """
  `GAMEND_REALTIME_SOCKET_LIMIT_POLICY`, over real connections: what a client
  gets is a close frame, and the code in it is what tells an SDK not to
  reconnect, so it is read off the wire.
  """
  # Settings are global Application config.
  use GamendWeb.ConnCase, async: false

  import Gamend.AccountsFixtures

  alias Gamend.SettingsHelpers
  alias GamendWeb.Auth.Guardian
  alias GamendWeb.ConnectionTracker

  setup do
    server =
      start_supervised!(
        {Bandit, plug: GamendWeb.Endpoint, port: 0, ip: :loopback, startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    user = user_fixture()
    {:ok, token, _claims} = Guardian.encode_and_sign(user)
    %{port: port, user: user, token: token}
  end

  defp configure(limits, policy) do
    put(:gamend_web, GamendWeb.Realtime, :socket_limit_policy, policy)
    for {key, value} <- limits, do: put(:gamend_core, Gamend.Limits, key, value)
  end

  defp put(app, module, key, value) do
    previous = Application.get_env(app, module, [])
    on_exit(fn -> Application.put_env(app, module, previous) end)
    SettingsHelpers.put(app, module, key, value)
  end

  # The HTTP status, and the socket to read frames from.
  defp open(port, token) do
    {:ok, tcp} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false])

    :ok =
      :gen_tcp.send(tcp, [
        "GET /socket/websocket?vsn=2.0.0&token=#{token} HTTP/1.1\r\n",
        "host: localhost\r\nconnection: Upgrade\r\nupgrade: websocket\r\n",
        "sec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\nsec-websocket-version: 13\r\n\r\n"
      ])

    {:ok, "HTTP/1.1 " <> <<status::binary-size(3), _rest::binary>>} = :gen_tcp.recv(tcp, 0, 5_000)
    {String.to_integer(status), tcp}
  end

  defp closed_with(tcp) do
    {:ok, <<0x88, size, code::16, reason::binary>>} = :gen_tcp.recv(tcp, 0, 5_000)
    assert byte_size(reason) == size - 2
    {code, reason}
  end

  defp open?(tcp), do: :gen_tcp.recv(tcp, 0, 100) == {:error, :timeout}

  test "by default the new socket is refused and the old one stays", ctx do
    configure([max_sockets_per_user: 1], :reject)

    {101, first} = open(ctx.port, ctx.token)
    {403, _second} = open(ctx.port, ctx.token)

    assert open?(first)
  end

  test "replace: the last connection wins, and the old one is told why", ctx do
    configure([max_sockets_per_user: 1], :replace)

    {101, first} = open(ctx.port, ctx.token)
    {101, second} = open(ctx.port, ctx.token)

    assert closed_with(first) == {4001, "connection_replaced"}
    assert open?(second)
    # Counted out at once, not when its peer answers the close.
    assert ConnectionTracker.count_ws_sockets(ctx.user.id) == 1
  end

  test "replace: only the oldest goes when the limit is above one", ctx do
    configure([max_sockets_per_user: 2], :replace)

    {101, first} = open(ctx.port, ctx.token)
    {101, second} = open(ctx.port, ctx.token)
    assert open?(first)

    {101, third} = open(ctx.port, ctx.token)

    assert {4001, _} = closed_with(first)
    assert open?(second)
    assert open?(third)
  end

  test "replace: another account's sockets are left alone", ctx do
    configure([max_sockets_per_user: 1], :replace)
    {:ok, other_token, _claims} = Guardian.encode_and_sign(user_fixture())

    {101, first} = open(ctx.port, ctx.token)
    {101, other} = open(ctx.port, other_token)

    assert open?(first)
    assert open?(other)
  end

  test "replace: no limit, nothing to replace", ctx do
    configure([max_sockets_per_user: 0], :replace)

    {101, first} = open(ctx.port, ctx.token)
    {101, second} = open(ctx.port, ctx.token)

    assert open?(first)
    assert open?(second)
  end

  test "replace: sockets opening together leave one", ctx do
    configure([max_sockets_per_user: 1], :replace)

    parent = self()

    sockets =
      1..8
      |> Task.async_stream(
        fn _ ->
          {101, tcp} = open(ctx.port, ctx.token)
          :ok = :gen_tcp.controlling_process(tcp, parent)
          tcp
        end,
        max_concurrency: 8
      )
      |> Enum.map(fn {:ok, tcp} -> tcp end)

    assert Enum.count(sockets, &open?/1) == 1
    assert ConnectionTracker.count_ws_sockets(ctx.user.id) == 1
  end

  test "replace: a full server still lets a player change device", ctx do
    {101, first} = open(ctx.port, ctx.token)

    configure(
      [max_sockets_per_user: 1, max_sockets: ConnectionTracker.count_all_ws_sockets()],
      :replace
    )

    {:ok, other_token, _claims} = Guardian.encode_and_sign(user_fixture())
    {403, _other} = open(ctx.port, other_token)
    {101, second} = open(ctx.port, ctx.token)

    assert {4001, _} = closed_with(first)
    assert open?(second)
  end
end
