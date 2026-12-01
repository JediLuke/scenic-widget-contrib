defmodule ScenicWidgets.ListSelectorOutsidePressTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.State

  defp state(opts) do
    State.new(Map.merge(%{frame: %{size: {1600, 1300}}, items: [%{name: "A"}]}, Map.new(opts)))
  end

  test "by default every press outside the dialog cancels it, even at once" do
    s = state([])
    assert s.ignore_outside_press_ms == 0
    refute State.outside_press_ignored?(s, s.opened_at)
  end

  test "with ignore_outside_press_ms an outside press that soon after opening is ignored" do
    s = state(ignore_outside_press_ms: 500)
    assert State.outside_press_ignored?(s, s.opened_at)
    assert State.outside_press_ignored?(s, s.opened_at + 60)
    assert State.outside_press_ignored?(s, s.opened_at + 499)
  end

  test "after ignore_outside_press_ms an outside press cancels again" do
    s = state(ignore_outside_press_ms: 500)
    refute State.outside_press_ignored?(s, s.opened_at + 500)
    refute State.outside_press_ignored?(s, s.opened_at + 5_000)
  end
end
