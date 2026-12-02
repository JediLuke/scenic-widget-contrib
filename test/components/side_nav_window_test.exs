defmodule ScenicWidgets.SideNav.WindowTest do
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.SideNav.{Item, Reducer, Renderizer, State}
  alias Widgex.Frame

  defp state(count, title \\ fn i -> "tidbit #{i}" end) do
    items = for i <- 1..count, do: %Item{id: "t#{i}", title: title.(i), type: :page}
    State.new(%{frame: Frame.new(pin: {0, 0}, size: {260, 600}), tree: items})
  end

  defp primitive_count(state), do: Renderizer.initial_render(Graph.build(), state).primitives |> map_size()

  defp drawn?(graph, id), do: Graph.get(graph, String.to_atom("item_text_#{id}")) != []

  test "a SideNav of 2,500 items draws a graph bounded by its frame, not by the item count" do
    small = primitive_count(state(60))
    large = primitive_count(state(2_500))

    assert large == small
    assert large < 1_000
  end

  test "rows in view are drawn with their semantic text ids; rows far below are not" do
    graph = Renderizer.initial_render(Graph.build(), state(2_500))

    assert drawn?(graph, "t1")
    assert drawn?(graph, "t20")
    refute drawn?(graph, "t2000")
  end

  test "scrolling into rows that were not drawn draws them" do
    old = state(2_500)
    graph = Renderizer.initial_render(Graph.build(), old)
    target = old.item_bounds["t2000"]
    new = %{old | scroll: %{old.scroll | offset_y: target.y}}

    graph = Renderizer.update_render(graph, old, new)

    assert drawn?(graph, "t2000")
    refute drawn?(graph, "t1")
  end

  test "the focus ring follows Down, also when Down scrolls the list" do
    old = %{State.set_focused(state(2_500), "t1") | focused: true}
    graph = Renderizer.initial_render(Graph.build(), old)

    new = Enum.reduce(1..40, old, fn _, s -> Reducer.handle_key_down(s) end)
    assert new.focused_id == "t41"
    assert new.scroll.offset_y > 0

    graph = Renderizer.update_render(graph, old, new)
    [row] = Graph.get(graph, :row_t41)
    [ring_row] = Graph.get(graph, :row_t1)

    assert ring_count(graph, row) == 1
    assert ring_count(graph, ring_row) == 0
  end

  # A row group holds a focus ring when one of its rects is stroked (no other
  # rect in a row has a stroke).
  defp ring_count(graph, %{data: child_uids}) do
    Enum.count(child_uids, fn uid ->
      p = graph.primitives[uid]
      p.module == Scenic.Primitive.Rectangle and Map.has_key?(p.styles, :stroke)
    end)
  end
end
