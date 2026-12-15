defmodule Gamend.CoalesceTest do
  # Not async: it starts the one named process, which the suite runs without.
  use ExUnit.Case, async: false

  alias Gamend.Coalesce

  defp run(key, message) do
    me = self()
    Coalesce.run(key, fn -> send(me, message) end)
  end

  test "runs at once where the process is not running" do
    run(:a, :ran)
    assert_received :ran
  end

  describe "with the process running" do
    setup do
      start_supervised!({Coalesce, window_ms: 50})
      :ok
    end

    test "a burst with one key runs once, other keys on their own" do
      for n <- 1..20, do: run(:a, {:a, n})
      run(:b, :b)

      refute_received {:a, _}
      assert_receive {:a, 1}
      assert_receive :b
      refute_receive {:a, _}, 100
    end

    test "a change made while the function runs schedules another run" do
      me = self()

      Coalesce.run(:a, fn ->
        run_again = fn -> send(me, :second) end
        Coalesce.run(:a, run_again)
        send(me, :first)
      end)

      assert_receive :first
      assert_receive :second
    end
  end
end
