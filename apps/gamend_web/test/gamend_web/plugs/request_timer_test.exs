defmodule GamendWeb.Plugs.RequestTimerTest do
  use GamendWeb.ConnCase, async: false

  alias GamendWeb.Plugs.RequestTimer

  setup do
    old = Application.get_env(:gamend_web, :slow_request_threshold_ms, :unset)
    # Every request is slow here. Far below zero: a body read before the timer
    # starts is taken off a duration that never held it.
    Application.put_env(:gamend_web, :slow_request_threshold_ms, -60_000.0)

    on_exit(fn ->
      case old do
        :unset -> Application.delete_env(:gamend_web, :slow_request_threshold_ms)
        value -> Application.put_env(:gamend_web, :slow_request_threshold_ms, value)
      end
    end)
  end

  defp slow_log(conn) do
    ExUnit.CaptureLog.capture_log(fn ->
      conn
      |> RequestTimer.call(RequestTimer.init([]))
      |> Plug.Conn.send_resp(200, "")
    end)
  end

  test "Apple's first-sign-in user field is redacted" do
    user =
      ~s({"email":"x7@privaterelay.appleid.com","name":{"firstName":"Ada","lastName":"Byron"}})

    log =
      Plug.Test.conn(:post, "/auth/apple/callback", %{
        "code" => "c-123",
        "state" => "s-456",
        "user" => user
      })
      |> slow_log()

    assert log =~ "Slow Request: POST /auth/apple/callback"
    assert log =~ ~s("user" => "[FILTERED]")
    refute log =~ "privaterelay"
    refute log =~ "Byron"
    refute log =~ "c-123"
  end

  test "a nested user form and email or name fields are redacted" do
    log =
      Plug.Test.conn(:post, "/users/register", %{
        "user" => %{"email" => "ada@example.com", "username" => "ada"},
        "login_email" => "ada@example.com",
        "first_name" => "Ada",
        "phone_number" => "+40 700 000 000",
        "lobby" => "harbour"
      })
      |> slow_log()

    refute log =~ "ada@example.com"
    refute log =~ "Ada"
    refute log =~ "+40"
    assert log =~ ~s("lobby" => "harbour")
  end

  test "a webhook's big body is cut to a kilobyte, and the duration still ends the line" do
    commit = Map.new(1..20, &{"field_#{&1}", String.duplicate("x", 300)})

    log =
      Plug.Test.conn(:post, "/cloud/hooks/github", %{
        "ref" => "refs/heads/main",
        "commits" => List.duplicate(commit, 20)
      })
      |> slow_log()

    assert log =~ "Slow Request: POST /cloud/hooks/github body="
    assert log =~ ~r/\.\.\.\[truncated\] took \d+\.\d{3}ms/
    assert byte_size(log) < 1_500
  end

  test "a body the endpoint read says how long reading it took, before the duration" do
    wait_ms = 20

    log =
      Plug.Test.conn(:post, "/visit", %{"p" => "/tests"})
      |> RequestTimer.reading_body(fn conn ->
        Process.sleep(wait_ms)
        conn
      end)
      |> slow_log()

    assert [_, read] =
             Regex.run(
               ~r/body=%\{"p" => "\/tests"\} \(read in (\d+\.\d{3})ms\) took \d+\.\d{3}ms/,
               log
             )

    assert String.to_float(read) >= wait_ms
  end

  test "the endpoint times its own read of a body", %{conn: conn} do
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        post(conn, "/api/v1/login", %{email: "nobody@example.com", password: "not the password"})
      end)

    assert log =~ ~r/Slow Request: POST \/api\/v1\/login body=.+ \(read in \d+\.\d{3}ms\) took/
  end

  test "a request with no body names no read time" do
    log =
      Plug.Test.conn(:get, "/courses?page=2")
      |> Plug.Conn.fetch_query_params()
      |> RequestTimer.reading_body(& &1)
      |> slow_log()

    assert log =~ ~s(query=%{"page" => "2"} took)
    refute log =~ "read in"
  end

  test "keys that only contain a redacted word stay readable" do
    log =
      Plug.Test.conn(:get, "/courses/download?country_code=RO&name=Unit+1&user_count=3")
      |> Plug.Conn.fetch_query_params()
      |> slow_log()

    assert log =~ ~s("country_code" => "RO")
    assert log =~ ~s("name" => "Unit 1")
    assert log =~ ~s("user_count" => "3")
  end
end
