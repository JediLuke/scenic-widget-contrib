defmodule ScenicWidgets.MenuBar.ApiItemIdsTest do
  # `Api.menu_item_ids/2` (Merlinex M-468): the ids of the items a press
  # chooses, in menu order. A separator (M-450) and a disabled item (M-86)
  # choose nothing, so they are left out, as `State` passes them by; a
  # sub-menu's header opens its sub-menu and is left out too.
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar.{Api, State}

  defp bar(menu_map) do
    State.new(%{
      frame: %{pin: %{x: 0, y: 0}, size: %{width: 600, height: 40}},
      menu_map: menu_map
    })
  end

  test "a menu of plain items lists every id, in order" do
    state = bar(%{file: {"File", [{"new", "New"}, {"open", "Open"}]}})
    assert Api.menu_item_ids(state, :file) == ["new", "open"]
  end

  test "a menu holding a separator, a disabled item and an action item lists only the choosable ids" do
    items = [
      {"new", "New"},
      :separator,
      {"close", "Close", :disabled},
      {"save", "Save", fn -> :saved end},
      {:sub_menu, "Recent", [{"recent_1", "One"}]},
      :separator,
      {"quit", "Quit"}
    ]

    state = bar(%{file: {"File", items}})
    assert Api.menu_item_ids(state, :file) == ["new", "save", "quit"]
  end
end
