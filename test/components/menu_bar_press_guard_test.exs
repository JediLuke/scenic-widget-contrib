defmodule ScenicWidgets.MenuBar.PressGuardTest do
  # The press the bar swallows just after an item was chosen (Merlinex M-288,
  # F-218): one that hits nothing on the bar, i.e. the second press of a
  # double-click on the item, lands where the closed dropdown was.
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar
  alias ScenicWidgets.MenuBar.State

  defp closed_bar do
    State.new(%{
      frame: %{pin: %{x: 0, y: 0}, size: %{width: 600, height: 40}},
      menu_map: %{file: {"File", [{"new", "New"}, {"open", "Open..."}]}}
    })
  end

  test "a press below the bar, where the dropdown's item was, is swallowed" do
    assert MenuBar.press_swallowed?(closed_bar(), {75, 240})
  end

  test "a press on a header is not swallowed: it opens that menu" do
    refute MenuBar.press_swallowed?(closed_bar(), {20, 20})
  end

  test "a press on the bar beside the headers hits nothing and is swallowed" do
    assert MenuBar.press_swallowed?(closed_bar(), {590, 20})
  end
end
