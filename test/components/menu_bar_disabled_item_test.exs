defmodule ScenicWidgets.MenuBar.DisabledItemTest do
  # A disabled item, `{id, label, :disabled}` (Merlinex M-86, F-054): it keeps
  # its row, so the items under it keep their places, but it is drawn dim,
  # never lit, and a press on it chooses nothing and leaves the menu open.
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.MenuBar.{OptimizedRenderizer, Reducer, State}

  # File's dropdown: "New" is the row x 5..145, y 45..75; "Close" y 75..105;
  # "Quit" y 105..135.
  @close_point {75, 90}
  @quit_point {75, 120}

  defp bar(close) do
    State.new(%{
      frame: %{pin: %{x: 0, y: 0}, size: %{width: 600, height: 40}},
      menu_map: %{file: {"File", [{"new", "New"}, close, {"quit", "Quit"}]}}
    })
  end

  defp open(close), do: %{bar(close) | active_menu: :file}

  test "a disabled item keeps its row: the item under it stays where it was" do
    assert State.item_at(open({"close", "Close"}), @quit_point) == "quit"
    assert State.item_at(open({"close", "Close", :disabled}), @quit_point) == "quit"
  end

  test "a press on a disabled item chooses nothing and the menu stays open" do
    assert State.item_at(open({"close", "Close"}), @close_point) == "close"
    assert State.item_at(open({"close", "Close", :disabled}), @close_point) == nil

    state = open({"close", "Close", :disabled})
    assert {:noop, %State{active_menu: :file}} = Reducer.handle_click(state, @close_point)
    assert {:menu_item_clicked, "quit", _} = Reducer.handle_click(state, @quit_point)
  end

  test "the pointer over a disabled item lights nothing" do
    lit = Reducer.handle_cursor_pos(open({"close", "Close"}), @close_point)
    assert lit.hovered_dropdown == {:file, "close"}

    unlit = Reducer.handle_cursor_pos(open({"close", "Close", :disabled}), @close_point)
    assert unlit.hovered_dropdown == nil
  end

  test "a disabled item's label is drawn dim, the others in the menu's text colour" do
    state = bar({"close", "Close", :disabled})
    graph = OptimizedRenderizer.initial_render(Graph.build(), state)

    close_text = Graph.get!(graph, {:dropdown_item_text, :file, "close"})
    quit_text = Graph.get!(graph, {:dropdown_item_text, :file, "quit"})

    assert close_text.data == "Close"
    assert close_text.styles.fill != quit_text.styles.fill
  end
end
