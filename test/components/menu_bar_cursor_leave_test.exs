defmodule ScenicWidgets.MenuBar.CursorLeaveTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar
  alias ScenicWidgets.MenuBar.Reducer

  # With no menu open the bar hears no cursor move once the pointer is off it,
  # so a header stayed lit over the host's content until Scenic's
  # `:cursor_leave` from the header was answered (Merlinex M-227, F-167).

  defp bar do
    {:ok, data} =
      MenuBar.validate(%{
        frame: Widgex.Frame.new(pin: {0, 0}, size: {800, 40}),
        menu_map: [
          {:sub_menu, "File", [{"new", "New"}, {"quit", "Quit"}]},
          {:sub_menu, "Edit", [{"undo", "Undo"}]}
        ]
      })

    MenuBar.State.new(data)
  end

  test "a leave from the hovered header clears the highlight" do
    hovered = Reducer.handle_cursor_pos(bar(), {20, 20})
    assert hovered.hovered_item != nil

    left = Reducer.handle_cursor_leave(hovered, hovered.hovered_item)
    assert left.hovered_item == nil
  end

  test "a leave from a header the pointer has already moved off changes nothing" do
    state = bar()
    on_file = Reducer.handle_cursor_pos(state, {20, 20})
    on_edit = Reducer.handle_cursor_pos(on_file, {second_header_x(state), 20})
    assert on_edit.hovered_item not in [nil, on_file.hovered_item]

    assert Reducer.handle_cursor_leave(on_edit, on_file.hovered_item) == on_edit
  end

  test "a leave while a menu is open leaves the open menu's header to the pointer moves" do
    hovered = Reducer.handle_cursor_pos(bar(), {20, 20})
    {_, open} = Reducer.handle_click(hovered, {20, 20})
    assert open.active_menu != nil

    assert Reducer.handle_cursor_leave(open, open.hovered_item) == open
  end

  # A point inside the second header: the first x right of "File" that hovers
  # another header.
  defp second_header_x(state) do
    first = Reducer.handle_cursor_pos(state, {20, 20}).hovered_item

    Enum.find(20..400//5, fn x ->
      Reducer.handle_cursor_pos(state, {x, 20}).hovered_item not in [nil, first]
    end)
  end
end
