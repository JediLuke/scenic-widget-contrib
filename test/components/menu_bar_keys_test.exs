defmodule ScenicWidgets.MenuBar.KeysTest do
  # Keys in an open menu (Merlinex M-461, F-368): Down/Up light the rows a
  # press acts on, passing separators and disabled rows by; Right/Left move
  # into and out of a sub-menu, or across the bar; Enter chooses the lit row
  # as a press does.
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
             :separator,
             {"close", "Close", :disabled},
             {:sub_menu, "Recent", [{"r0", "Dim", :disabled}, {"r1", "One"}, :separator, {"r2", "Two"}]},
             {"quit", "Quit", fn -> send(self(), :quit_ran) end}
           ]},
        b_edit: {"Edit", [{"undo", "Undo"}]},
        c_view: {"View", [{"dim", "Dim", :disabled}]}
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

  test "Down lights the first row, then each row a press acts on, wrapping" do
    lit =
      Enum.scan(1..5, open(:a_file), fn _, s -> keys(s, [:key_down]) end)
      |> Enum.map(& &1.hovered_dropdown)

    assert lit == [
             {:a_file, "new"},
             {:a_file, "submenu_recent"},
             {:a_file, "quit"},
             {:a_file, "new"},
             {:a_file, "submenu_recent"}
           ]
  end

  test "Up from nothing lights the last row, and goes back past the dim one" do
    assert keys(open(:a_file), [:key_up]).hovered_dropdown == {:a_file, "quit"}
    assert keys(open(:a_file), [:key_up, :key_up, :key_up]).hovered_dropdown == {:a_file, "new"}
  end

  test "a menu with nothing to choose lights nothing" do
    assert keys(open(:c_view), [:key_down, :key_up]).hovered_dropdown == nil
  end

  test "Right and Left open the next and previous menu, wrapping, nothing lit" do
    state = keys(open(:a_file), [:key_down, :key_right])
    assert {state.active_menu, state.hovered_dropdown} == {:b_edit, nil}
    assert keys(open(:a_file), [:key_left]).active_menu == :c_view
    assert keys(open(:c_view), [:key_right]).active_menu == :a_file
  end

  test "Enter chooses the lit item, runs its action and closes the menu" do
    state = keys(open(:a_file), [:key_up])
    assert {:menu_item_clicked, "quit", closed} = Reducer.handle_key(state, :key_enter)
    assert closed.active_menu == nil
    assert_received :quit_ran

    assert {:menu_item_clicked, "new", _} =
             Reducer.handle_key(keys(open(:a_file), [:key_down]), :key_enter)
  end

  test "Right on a sub-menu's header opens it and lights its first row a press acts on" do
    state = keys(open(:a_file), [:key_down, :key_down, :key_right])
    assert state.active_sub_menus == %{a_file: "submenu_recent"}
    assert state.hovered_dropdown == {"submenu_recent", "r1"}
    assert state.active_menu == :a_file
  end

  test "Down and Up move inside the open sub-menu, wrapping, past its dim row and rule" do
    state = keys(open(:a_file), [:key_down, :key_down, :key_right, :key_down])
    assert state.hovered_dropdown == {"submenu_recent", "r2"}
    assert keys(state, [:key_down]).hovered_dropdown == {"submenu_recent", "r1"}
    assert keys(state, [:key_up, :key_up]).hovered_dropdown == {"submenu_recent", "r2"}
    assert keys(state, [:key_down]).active_sub_menus == %{a_file: "submenu_recent"}
  end

  test "Left in a sub-menu closes it and lights its header; Left again moves the bar" do
    state = keys(open(:a_file), [:key_down, :key_down, :key_right, :key_left])
    assert state.active_sub_menus == %{}
    assert state.hovered_dropdown == {:a_file, "submenu_recent"}
    assert keys(state, [:key_left]).active_menu == :c_view
  end

  test "Enter on a sub-menu's header opens it as Right does; Enter in it chooses the row" do
    state = keys(open(:a_file), [:key_down, :key_down])
    assert {:noop, opened} = Reducer.handle_key(state, :key_enter)
    assert opened == keys(state, [:key_right])
    assert {:menu_item_clicked, "r2", closed} = Reducer.handle_key(keys(opened, [:key_down]), :key_enter)
    assert {closed.active_menu, closed.active_sub_menus} == {nil, %{}}
  end

  test "Right on an item moves the bar" do
    assert keys(open(:a_file), [:key_down, :key_right]).active_menu == :b_edit
  end

  test "Enter with nothing lit, and any key with no menu open, does nothing" do
    assert {:noop, open(:a_file)} == Reducer.handle_key(open(:a_file), :key_enter)
    assert {:noop, bar()} == Reducer.handle_key(bar(), :key_down)
    assert {:noop, bar()} == Reducer.handle_key(bar(), :key_enter)
  end
end
