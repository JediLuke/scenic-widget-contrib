defmodule ScenicWidgets.MenuBar.PressGuardTest do
  # The press the bar swallows just after an item was chosen (Merlinex M-288,
  # F-218): only the second press of a double-click on the item, i.e. one at
  # the item's own point, where the closed dropdown was. Any other press in
  # the guard's window (a prompt or dialog the item opened, a row elsewhere)
  # is passed on to what is under it.
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar
  alias ScenicWidgets.MenuBar.State

  @item_point {75, 240}

  defp closed_bar do
    State.new(%{
      frame: %{pin: %{x: 0, y: 0}, size: %{width: 600, height: 40}},
      menu_map: %{file: {"File", [{"new", "New"}, {"open", "Open..."}]}}
    })
  end

  test "the second press of a double-click, at the item's point, is swallowed" do
    assert MenuBar.press_swallowed?(closed_bar(), @item_point, {75, 240})
    assert MenuBar.press_swallowed?(closed_bar(), @item_point, {78, 237})
  end

  test "a press away from the item's point (a prompt's button) is passed on" do
    refute MenuBar.press_swallowed?(closed_bar(), @item_point, {700, 600})
    refute MenuBar.press_swallowed?(closed_bar(), @item_point, {75, 260})
    refute MenuBar.press_swallowed?(closed_bar(), @item_point, {90, 240})
  end

  test "a press on a header is not swallowed: it opens that menu" do
    refute MenuBar.press_swallowed?(closed_bar(), {20, 22}, {20, 20})
  end
end
