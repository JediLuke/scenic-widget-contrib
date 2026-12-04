defmodule ScenicWidgets.MenuBar.EscapeTest do
  # Escape closes the innermost open level (Merlinex M-540, F-443), as GTK,
  # Windows and macOS menus do: an open sub-menu first, lighting its header
  # in the level it was opened from (as Left does), and only then the menu.
  # One Escape too many used to land on whatever the menu covered.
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
             {:sub_menu, "Recent", [{"r1", "One"}, {:sub_menu, "Older", [{"o1", "Old"}]}]},
             {"quit", "Quit"}
           ]},
        b_edit: {"Edit", [{"undo", "Undo"}]}
      }
    })
  end

  defp open(menu), do: %{bar() | active_menu: menu, hovered_item: menu}

  defp keys(state, keys) do
    Enum.reduce(keys, state, fn key, s ->
      {:noop, s} = Reducer.handle_key(s, key)
      s
    end)
  end

  test "Escape in a sub-menu closes only it and lights its header; a second Escape closes the menu" do
    in_recent = keys(open(:a_file), [:key_down, :key_down, :key_right])
    assert in_recent.active_sub_menus == %{a_file: "submenu_recent"}

    once = Reducer.handle_escape(in_recent)
    assert once.active_menu == :a_file
    assert once.active_sub_menus == %{}
    assert once.hovered_dropdown == {:a_file, "submenu_recent"}

    twice = Reducer.handle_escape(once)
    assert twice.active_menu == nil
    assert twice.active_sub_menus == %{}
    assert twice.hovered_dropdown == nil
  end

  test "with a sub-menu open inside a sub-menu, Escape closes the deepest one first" do
    in_older = keys(open(:a_file), [:key_down, :key_down, :key_right, :key_down, :key_right])
    assert in_older.active_sub_menus == %{:a_file => "submenu_recent", "submenu_recent" => "submenu_older"}

    once = Reducer.handle_escape(in_older)
    assert once.active_sub_menus == %{a_file: "submenu_recent"}
    assert once.hovered_dropdown == {"submenu_recent", "submenu_older"}

    twice = Reducer.handle_escape(once)
    assert twice.active_sub_menus == %{}
    assert twice.hovered_dropdown == {:a_file, "submenu_recent"}

    assert Reducer.handle_escape(twice).active_menu == nil
  end

  test "a sub-menu the pointer opened (its header lit, nothing lit inside) closes first too" do
    hovered = %{open(:a_file) | active_sub_menus: %{a_file: "submenu_recent"}, hovered_dropdown: {:a_file, "submenu_recent"}}

    once = Reducer.handle_escape(hovered)
    assert once.active_menu == :a_file
    assert once.active_sub_menus == %{}
    assert once.hovered_dropdown == {:a_file, "submenu_recent"}
  end

  test "with no sub-menu open Escape closes the menu, and with no menu open it changes nothing" do
    assert Reducer.handle_escape(keys(open(:a_file), [:key_down])).active_menu == nil
    assert Reducer.handle_escape(bar()) == bar()
  end
end
