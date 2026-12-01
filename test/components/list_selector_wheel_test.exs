defmodule ScenicWidgets.ListSelectorWheelTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.State

  # 30 rows in a 1600×1300 window: the dialog (450 wide) is centred, so its
  # list spans x dialog_x+20 .. dialog_x+430 and y dialog_y+75 .. +75+220.
  defp state do
    items = for i <- 1..30, do: %{name: "Row #{i}"}
    State.new(%{frame: %{size: {1600, 1300}}, items: items})
  end

  defp list_point(s), do: {s.dialog_x + 200, s.dialog_y + 75 + 100}

  test "a wheel over the list scrolls it" do
    s = state()
    assert State.wheel(s, list_point(s), -2).scroll_offset == 40
  end

  test "a wheel over the window outside the dialog leaves the list where it is (Merlinex F-271)" do
    s = state()
    {_, list_y} = list_point(s)
    # the dimmed sidebar, level with the list; the right panel; the menu bar
    for pos <- [{110, list_y}, {1450, list_y}, {110, 600}, {800, 10}] do
      assert State.wheel(s, pos, -2).scroll_offset == 0, "scrolled at #{inspect(pos)}"
    end
  end

  test "a wheel inside the dialog but off the list (title, buttons) leaves it too" do
    s = state()
    for pos <- [{s.dialog_x + 200, s.dialog_y + 30}, {s.dialog_x + 300, s.dialog_y + s.dimensions.dialog_height - 30}] do
      assert State.wheel(s, pos, -2).scroll_offset == 0, "scrolled at #{inspect(pos)}"
    end
  end

  test "the list is its drawn rect: level with it but beside the dialog is not the list" do
    s = state()
    {_, list_y} = list_point(s)
    assert State.in_list?(s, list_point(s))
    refute State.in_list?(s, {s.dialog_x - 100, list_y})
    refute State.in_list?(s, {s.dialog_x + s.dimensions.dialog_width + 100, list_y})
  end
  # The row under a still pointer after a wheel: a wheel scrolls the content
  # under it, so the lit row must follow, or the lit row and the row a press
  # ticks differ (Merlinex F-279).
  test "after a wheel the hover is the row now under the pointer" do
    s = state()
    pos = list_point(s)
    {_, y} = pos
    before = State.hover_at(s, pos)
    s = State.set_hover(s, before)
    s = State.wheel(s, pos, -3)
    assert s.scroll_offset == 60
    assert s.hover_index == State.index_at_position(s, y - s.dialog_y)
    # rows are 52 px and a notch 20 px: 60 px brings the next row under it
    assert s.hover_index == before + 1
  end

  test "a wheel that cannot scroll further leaves the hover on the row under the pointer" do
    s = state()
    pos = list_point(s)
    s = State.set_hover(s, State.hover_at(s, pos))
    assert State.wheel(s, pos, 2) == s
  end

  test "a wheel off the list leaves the hover alone" do
    s = state()
    s = State.set_hover(s, 4)
    assert State.wheel(s, {110, 600}, -2).hover_index == 4
  end

  test "the hover is nil over the scrollbar and past the last row" do
    s = state()
    bar = State.scrollbar(s)
    {_, y} = list_point(s)
    assert State.hover_at(s, {s.dialog_x + bar.x + 2, y}) == nil
    few = State.new(%{frame: %{size: {1600, 1300}}, items: [%{name: "One"}]})
    assert State.hover_at(few, {few.dialog_x + 200, few.dialog_y + 75 + 200}) == nil
    assert State.hover_at(few, {few.dialog_x + 200, few.dialog_y + 75 + few.dimensions.list_padding + 2}) == 0
  end
end
