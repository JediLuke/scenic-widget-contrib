defmodule ScenicWidgets.SideNav.FocusRingTest do
  # Merlinex M-105 (F-070): the focus ring says where the keys act, so it is
  # drawn only while the SideNav holds the keyboard (`focused`). After a :blur
  # (a text field or a dialog took the keys) the row keeps `focused_id`, so a
  # :focus puts the ring back on it, but no ring is drawn meanwhile.
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.SideNav.{Item, Renderizer, State}
  alias Widgex.Frame

  defp state(focused) do
    items = for i <- 1..5, do: %Item{id: "t#{i}", title: "tidbit #{i}", type: :page}

    %{
      State.set_focused(State.new(%{frame: Frame.new(pin: {0, 0}, size: {260, 600}), tree: items}), "t2")
      | focused: focused
    }
  end

  defp rings(graph) do
    Enum.count(graph.primitives, fn {_uid, p} ->
      p.module == Scenic.Primitive.Rectangle and Map.has_key?(p.styles, :stroke)
    end)
  end

  test "the focused row is ringed while the SideNav has the keyboard" do
    assert rings(Renderizer.initial_render(Graph.build(), state(true))) == 1
  end

  test "no ring is drawn while the SideNav is blurred, though the row keeps focused_id" do
    blurred = state(false)
    assert blurred.focused_id == "t2"
    assert rings(Renderizer.initial_render(Graph.build(), blurred)) == 0
  end

  test "a blur takes the ring away and a focus puts it back on the same row" do
    focused = state(true)
    blurred = state(false)
    graph = Renderizer.initial_render(Graph.build(), focused)

    graph = Renderizer.update_render(graph, focused, blurred)
    assert rings(graph) == 0

    graph = Renderizer.update_render(graph, blurred, focused)
    assert rings(graph) == 1
    [row] = Graph.get(graph, :row_t2)
    assert Enum.any?(row.data, fn uid -> Map.has_key?(graph.primitives[uid].styles, :stroke) end)
  end
end
