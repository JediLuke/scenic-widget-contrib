defmodule ScenicWidgets.MenuBar.ChosenItemUnlitTest do
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.MenuBar
  alias ScenicWidgets.MenuBar.{OptimizedRenderizer, Reducer}

  # An item chosen from a dropdown is drawn unlit the next time the menu
  # opens (Merlinex M-256, F-188). The choice closes the menu, and the
  # un-hover of the chosen item decided its row's id against the new state,
  # whose `active_menu` is already nil, so it touched a sub-menu id that does
  # not exist and the row kept the hover blue in the graph: every item ever
  # chosen was drawn lit on later opens.

  defp fill(graph, id) do
    [primitive] = Graph.get(graph, id)
    Scenic.Primitive.get_style(primitive, :fill)
  end

  test "a chosen item's row is back to the dropdown colour when the menu opens again" do
    {:ok, data} =
      MenuBar.validate(%{
        frame: Widgex.Frame.new(pin: {0, 0}, size: {800, 40}),
        menu_map: [{:sub_menu, "File", [{"new", "New"}, {"quit", "Quit"}]}]
      })

    closed = MenuBar.State.new(data)
    graph = OptimizedRenderizer.initial_render(Graph.build(), closed)
    row = {:dropdown_item_bg, :menu_0_file, "new"}

    on_header = Reducer.handle_cursor_pos(closed, {20, 20})
    graph = OptimizedRenderizer.update_render(graph, closed, on_header)
    {_, open} = Reducer.handle_click(on_header, {20, 20})
    graph = OptimizedRenderizer.update_render(graph, on_header, open)
    unlit = fill(graph, row)

    on_item = Reducer.handle_cursor_pos(open, {30, 60})
    assert on_item.hovered_dropdown == {:menu_0_file, "new"}
    graph = OptimizedRenderizer.update_render(graph, open, on_item)
    refute fill(graph, row) == unlit, "the row under the pointer should be lit"

    {:menu_item_clicked, "new", chosen} = Reducer.handle_click(on_item, {30, 60})
    assert chosen.active_menu == nil
    graph = OptimizedRenderizer.update_render(graph, on_item, chosen)

    on_header_again = Reducer.handle_cursor_pos(chosen, {20, 20})
    graph = OptimizedRenderizer.update_render(graph, chosen, on_header_again)
    {_, reopened} = Reducer.handle_click(on_header_again, {20, 20})
    graph = OptimizedRenderizer.update_render(graph, on_header_again, reopened)

    assert reopened.hovered_dropdown == nil
    assert fill(graph, row) == unlit
  end
end
