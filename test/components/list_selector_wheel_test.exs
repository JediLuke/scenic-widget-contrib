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
end
