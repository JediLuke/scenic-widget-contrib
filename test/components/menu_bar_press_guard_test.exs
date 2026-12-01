defmodule ScenicWidgets.MenuBar.PressGuardTest do
  # The press the bar swallows just after an item was chosen (Merlinex M-288,
  # F-218; M-307, F-234): only the second press of a double-click on the
  # item, i.e. one on the item's own row as the menu stood when it was chosen
  # (a hand drifts, 5 px and more), or within 4 px of the press that chose
  # it. Any other press in the guard's window (a prompt or dialog the item
  # opened, another row) is passed on to what is under it.
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar
  alias ScenicWidgets.MenuBar.State

  # File's dropdown: "New" is the row x 5..145, y 45..75; "Open..." y 75..105.
  @item_point {75, 60}

  defp closed_bar do
    State.new(%{
      frame: %{pin: %{x: 0, y: 0}, size: %{width: 600, height: 40}},
      menu_map: %{file: {"File", [{"new", "New"}, {"open", "Open..."}]}}
    })
  end

  defp chosen(point \\ @item_point), do: {point, %{closed_bar() | active_menu: :file}, "new"}

  test "the open menu's item under a press is the one the press chooses" do
    open = %{closed_bar() | active_menu: :file}
    assert State.item_at(open, {75, 60}) == "new"
    assert State.item_at(open, {75, 90}) == "open"
    assert State.item_at(open, {300, 60}) == nil
    assert State.item_at(closed_bar(), {75, 60}) == nil
  end

  test "the second press of a double-click, at the item's point, is swallowed" do
    assert MenuBar.press_swallowed?(closed_bar(), chosen(), {75, 60})
    assert MenuBar.press_swallowed?(closed_bar(), chosen(), {78, 57})
  end

  test "a second press that drifted 5 px or more on the item's row is swallowed (F-234)" do
    assert MenuBar.press_swallowed?(closed_bar(), chosen(), {75, 65})
    assert MenuBar.press_swallowed?(closed_bar(), chosen(), {79, 65})
    assert MenuBar.press_swallowed?(closed_bar(), chosen(), {120, 48})
  end

  test "near the row's edge the 4 px box still holds across into the next row" do
    assert MenuBar.press_swallowed?(closed_bar(), chosen({75, 74}), {75, 77})
    refute MenuBar.press_swallowed?(closed_bar(), chosen({75, 74}), {75, 85})
  end

  test "a press away from the item's row (a prompt's button, another row) is passed on" do
    refute MenuBar.press_swallowed?(closed_bar(), chosen(), {700, 600})
    refute MenuBar.press_swallowed?(closed_bar(), chosen(), {75, 90})
    refute MenuBar.press_swallowed?(closed_bar(), chosen(), {160, 60})
  end

  test "a press on a header is not swallowed: it opens that menu" do
    refute MenuBar.press_swallowed?(closed_bar(), chosen({20, 22}), {20, 20})
  end
end
