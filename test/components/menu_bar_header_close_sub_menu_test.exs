defmodule ScenicWidgets.MenuBar.HeaderCloseSubMenuTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar
  alias ScenicWidgets.MenuBar.Reducer

  # A press on a header closes the open menu's sub-menus with it, as a hover
  # onto another header and a choice do (Merlinex M-628, F-523). The press
  # kept `active_sub_menus`, so the sub-menu stayed drawn without its parent,
  # its rows dead, over what was under it.

  defp open_with_sub_menu do
    {:ok, data} =
      MenuBar.validate(%{
        frame: Widgex.Frame.new(pin: {0, 0}, size: {800, 40}),
        menu_map: [
          {:sub_menu, "File", [{:sub_menu, "Recent", [{"recent:a", "A"}, {"recent:b", "B"}]}, {"quit", "Quit"}]},
          {:sub_menu, "View", [{"river", "River"}]}
        ]
      })

    hovered = Reducer.handle_cursor_pos(MenuBar.State.new(data), {20, 20})
    {:noop, open} = Reducer.handle_click(hovered, {20, 20})
    assert open.active_menu != nil

    # The first row of File's dropdown is the sub-menu's trigger.
    {:noop, with_sub} = Reducer.handle_click(open, {20, 55})
    assert map_size(with_sub.active_sub_menus) > 0
    with_sub
  end

  test "a press on the open menu's header closes its sub-menu too" do
    {_, closed} = Reducer.handle_click(open_with_sub_menu(), {20, 20})
    assert closed.active_menu == nil
    assert closed.active_sub_menus == %{}
  end

  test "a press on another header opens that menu without the first menu's sub-menu" do
    state = open_with_sub_menu()
    view_x = 20 + 150
    {_, view} = Reducer.handle_click(state, {view_x, 20})
    assert view.active_menu != nil
    assert view.active_menu != state.active_menu
    assert view.active_sub_menus == %{}
  end
end
