defmodule ScenicWidgets.ListSelectorScrollbarTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.State

  # 30 rows in a 1600×1300 window (Merlinex's Add to… with 30 Lists): the
  # list overflows, so a scrollbar is drawn right of the rows (Merlinex M-361).
  defp state do
    items = for i <- 1..30, do: %{name: "Row #{i}"}
    State.new(%{frame: %{size: {1600, 1300}}, items: items})
  end

  defp bar_x(s), do: State.scrollbar(s).x + 3

  test "a scrollbar is drawn only when the rows overflow" do
    assert State.scrollbar(state())
    assert State.scrollbar(State.new(%{frame: %{size: {1600, 1300}}, items: [%{name: "One"}]})) == nil
  end

  test "the scrollbar column is not a row: no row is hit or lit there" do
    s = state()
    bar = State.scrollbar(s)
    thumb_mid = bar.thumb_y + bar.thumb_h / 2
    assert State.on_scrollbar?(s, bar_x(s), thumb_mid)
    refute State.in_rows?(s, {s.dialog_x + bar_x(s), s.dialog_y + thumb_mid})
    # a row's own drawn width is still a row
    assert State.in_rows?(s, {s.dialog_x + 200, s.dialog_y + thumb_mid})
    refute State.on_scrollbar?(s, 200, thumb_mid)
  end

  test "with no overflow the column right of the rows is not a scrollbar" do
    s = State.new(%{frame: %{size: {1600, 1300}}, items: [%{name: "One"}]})
    refute State.on_scrollbar?(s, s.dimensions.dialog_width - 28, 100)
  end

  test "a press on the thumb holds it and ticks nothing; a drag scrolls the list" do
    s = state()
    bar = State.scrollbar(s)
    press_y = bar.thumb_y + 5
    held = State.press_scrollbar(s, press_y)
    assert held.thumb_drag == {press_y, 0}
    assert held.scroll_offset == 0
    assert held.selected_index == s.selected_index

    # half the free track down is half the overflow down
    half = (bar.track_h - bar.thumb_h) / 2
    dragged = State.drag_thumb(held, press_y + half)
    assert_in_delta dragged.scroll_offset, bar.max_scroll / 2, 1

    # past the end clamps; back above the start returns to 0
    assert State.drag_thumb(held, press_y + 10_000).scroll_offset == bar.max_scroll
    assert State.drag_thumb(dragged, press_y - 10_000).scroll_offset == 0

    released = State.release_thumb(dragged)
    assert released.thumb_drag == nil
    assert State.drag_thumb(released, press_y + 50).scroll_offset == released.scroll_offset
  end

  test "a press on the track below the thumb pages down, above it pages up" do
    s = state()
    bar = State.scrollbar(s)
    down = State.press_scrollbar(s, bar.track_y + bar.track_h - 2)
    assert down.scroll_offset == s.dimensions.list_height
    assert down.thumb_drag == nil
    up_bar = State.scrollbar(down)
    up = State.press_scrollbar(down, up_bar.track_y + 1)
    assert up.scroll_offset == 0
  end
end
