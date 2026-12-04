defmodule ScenicWidgets.MenuBar.OtherButtonTest do
  # A right or middle press outside an open menu closes it, as a left press
  # there does and as GTK, Windows and macOS menus do (Merlinex M-552,
  # F-455). The bar holds the pointer while a menu is open, and such a press
  # used to fall into its catch-all: swallowed, the menu left open.
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar.{Reducer, State}

  defp bar do
    State.new(%{
      frame: %{pin: %{x: 0, y: 0}, size: %{width: 600, height: 40}},
      menu_map: %{
        a_file:
          {"File",
           [
             {"new", "New"},
             {:sub_menu, "Recent", [{"r1", "One"}]},
             {"quit", "Quit"}
           ]},
        b_edit: {"Edit", [{"undo", "Undo"}]}
      }
    })
  end

  defp open(menu), do: %{bar() | active_menu: menu, hovered_item: menu}

  defp centre(%{x: x, y: y, width: w, height: h}), do: {x + w / 2, y + h / 2}

  defp item_point(state, item_id) do
    state.dropdown_bounds |> Map.fetch!(state.active_menu) |> Map.fetch!(:items) |> Map.fetch!(item_id) |> centre()
  end

  test "outside the bar and the dropdown, the press closes the menu and clears its highlight" do
    closed = Reducer.handle_other_press(open(:a_file), {500, 400})
    assert closed.active_menu == nil
    assert closed.hovered_item == nil
    assert closed.hovered_dropdown == nil
    assert closed.active_sub_menus == %{}
  end

  test "with a sub-menu open, a press outside every level closes them all" do
    in_recent = %{open(:a_file) | active_sub_menus: %{a_file: "submenu_recent"}}
    closed = Reducer.handle_other_press(in_recent, {580, 1000})
    assert closed.active_menu == nil
    assert closed.active_sub_menus == %{}
  end

  test "on an item of the dropdown, the press chooses nothing and the menu stays open" do
    state = open(:a_file)
    assert Reducer.handle_other_press(state, item_point(state, "new")) == state
  end

  test "on the bar, a header included, the press changes nothing" do
    state = open(:a_file)
    assert Reducer.handle_other_press(state, {20, 20}) == state
    assert Reducer.handle_other_press(state, {590, 20}) == state
  end

  test "with no menu open, nothing changes" do
    assert Reducer.handle_other_press(bar(), {500, 400}) == bar()
  end
end
