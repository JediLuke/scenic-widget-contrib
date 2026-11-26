defmodule ScenicWidgets.MenuBar.HeaderCloseTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar
  alias ScenicWidgets.MenuBar.Reducer

  # A second press on an open menu's header closes it and leaves no header
  # highlighted, as Escape and a click outside do (Merlinex M-159, F-110).
  # The header's fill follows `hovered_item`, and with no menu open the bar
  # hears no cursor move once the pointer leaves it, so a `hovered_item`
  # left behind kept the header drawn as open.

  test "a second press on the open menu's header closes it and clears the header's highlight" do
    {:ok, data} =
      MenuBar.validate(%{
        frame: Widgex.Frame.new(pin: {0, 0}, size: {800, 40}),
        menu_map: [{:sub_menu, "File", [{"new", "New"}, {"quit", "Quit"}]}]
      })

    hovered = Reducer.handle_cursor_pos(MenuBar.State.new(data), {20, 20})
    assert hovered.hovered_item != nil

    {_, open} = Reducer.handle_click(hovered, {20, 20})
    assert open.active_menu == hovered.hovered_item

    {_, closed} = Reducer.handle_click(open, {20, 20})
    assert closed.active_menu == nil
    assert closed.hovered_item == nil
  end
end
