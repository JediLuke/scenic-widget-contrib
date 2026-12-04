defmodule ScenicWidgets.ListSelectorNewFrameTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.State

  # A host resized under an open dialog pushes its graph again with the new
  # frame: the dialog centres itself in it and keeps the row the user chose
  # and how far the list is scrolled (Merlinex M-579, F-478).

  defp state do
    items = for i <- 1..40, do: %{name: "Row #{i}"}
    State.new(%{frame: %{size: {1600, 1300}}, items: items})
  end

  test "put_frame/2 centres the dialog in the new frame" do
    s = State.put_frame(state(), %{pin: {0, 0}, size: {1300, 900}})
    d = s.dimensions

    assert s.frame.size == {1300, 900}
    assert s.dialog_x == (1300 - d.dialog_width) / 2
    assert s.dialog_y == (900 - d.dialog_height) / 2
  end

  test "put_frame/2 keeps the selection and the scroll" do
    s = State.select_last(state())
    assert s.scroll_offset > 0

    t = State.put_frame(s, %{size: {1300, 900}})
    assert t.selected_index == 39
    assert t.scroll_offset == s.scroll_offset
  end
end
