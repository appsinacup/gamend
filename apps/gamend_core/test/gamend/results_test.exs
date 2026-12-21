defmodule Gamend.ResultsTest do
  # `max_result_events` is global Application config.
  use Gamend.DataCase, async: false

  alias Gamend.AccountsFixtures
  alias Gamend.Results
  alias Gamend.Results.Event
  alias Gamend.Results.Result
  alias Gamend.SettingsHelpers

  setup do
    user = AccountsFixtures.user_fixture()
    {:ok, result} = Results.start(user.id, "match")
    %{result: result}
  end

  test "records events while open, and a play ends once", %{result: result} do
    assert {:ok, %Event{key: "goal", value: 1.0}} = Results.record(result, "goal", 1)
    assert {:ok, %{status: "ended"}} = Results.finish(result)
    assert {:error, :already_ended} = Results.finish(result)
    assert {:error, :not_found} = Results.finish(Ecto.UUID.generate())
  end

  test "an event recorded through a copy read before the end is refused", %{result: result} do
    # `result` still says open: the end is read under the result's lock, not
    # from the copy, so nothing is written after the play has ended.
    {:ok, _ended} = Results.finish(result)

    assert {:error, :ended} = Results.record(result, "late", 1)
    assert {:error, :ended} = Results.record(result.id, "late", 1)
    assert Results.count_events(result.id) == 0
  end

  test "a delete that another delete beat answers not_found", %{result: result} do
    assert {:ok, _} = Results.record(result, "goal", 1)
    assert {:ok, _deleted} = Results.delete(result)
    assert Results.get(result.id) == nil
    assert Results.count_events(result.id) == 0

    # The struct still names the row, and the delete answers rather than
    # raising `Ecto.StaleEntryError`.
    assert {:error, :not_found} = Results.delete(result)
  end

  test "stops at max_result_events", %{result: result} do
    SettingsHelpers.put(:gamend_core, Gamend.Limits, :max_result_events, 2)
    on_exit(fn -> SettingsHelpers.delete(:gamend_core, Gamend.Limits, :max_result_events) end)

    assert {:ok, _} = Results.record(result, "a")
    assert {:ok, _} = Results.record(result, "b")
    assert {:error, :too_many_events} = Results.record(result, "c")
  end

  describe "update_metadata/2" do
    test "merges a map, by struct or id, and keeps the other keys", %{result: result} do
      assert {:ok, %Result{metadata: %{"seed" => 7}}} =
               Results.update_metadata(result, %{"seed" => 7})

      # `result` is the copy from the start: what is stored is merged into.
      assert {:ok, updated} = Results.update_metadata(result, %{"deck" => ["a", "b"]})
      assert updated.metadata == %{"seed" => 7, "deck" => ["a", "b"]}

      # An atom key names the stored one instead of standing beside it.
      assert {:ok, _} = Results.update_metadata(result.id, %{seed: 8})
      assert Results.get(result.id).metadata == %{"seed" => 8, "deck" => ["a", "b"]}
    end

    test "a function answers the whole new map", %{result: result} do
      {:ok, _} = Results.update_metadata(result, %{"seed" => 7, "draft" => true})

      assert {:ok, %Result{metadata: %{"seed" => 7} = metadata}} =
               Results.update_metadata(result, &Map.delete(&1, "draft"))

      refute Map.has_key?(metadata, "draft")
      assert {:ok, %Result{metadata: empty}} = Results.update_metadata(result, fn _ -> %{} end)
      assert empty == %{}
      assert {:error, %Ecto.Changeset{}} = Results.update_metadata(result, fn _ -> :nope end)
    end

    test "an ended or missing play is refused", %{result: result} do
      {:ok, _ended} = Results.finish(result)

      assert {:error, :ended} = Results.update_metadata(result, %{"seed" => 7})
      assert {:error, :ended} = Results.update_metadata(result.id, %{})
      assert Results.get(result.id).metadata == %{}

      assert {:error, :not_found} = Results.update_metadata(Ecto.UUID.generate(), %{"seed" => 7})
      assert {:error, :not_found} = Results.update_metadata("not-an-id", %{"seed" => 7})
    end

    test "the merged map is held to max_metadata_size", %{result: result} do
      SettingsHelpers.put(:gamend_core, Gamend.Limits, :max_metadata_size, 40)
      on_exit(fn -> SettingsHelpers.delete(:gamend_core, Gamend.Limits, :max_metadata_size) end)

      # Each fits alone; together they do not.
      assert {:ok, _} = Results.update_metadata(result, %{"a" => String.duplicate("x", 20)})

      assert {:error, %Ecto.Changeset{errors: [metadata: _]}} =
               Results.update_metadata(result, %{"b" => String.duplicate("x", 20)})

      assert Map.keys(Results.get(result.id).metadata) == ["a"]
    end

    test "pushes the change to the owner, and nothing when there is none", %{result: result} do
      Phoenix.PubSub.subscribe(Gamend.PubSub, "user:#{result.user_id}")
      id = result.id

      {:ok, _} = Results.update_metadata(result, %{"seed" => 7})
      assert_receive {:result_updated, %Result{id: ^id, metadata: %{"seed" => 7}}}

      assert {:ok, %Result{metadata: %{"seed" => 7}}} =
               Results.update_metadata(result, %{"seed" => 7})

      refute_receive {:result_updated, _}, 50
    end
  end
end
