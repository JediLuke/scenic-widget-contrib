defmodule ScenicWidgets.ListSelectorEmptyLabelTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.{State, Renderer}

  # Merlinex M-317: a picker with nothing to offer drew an empty box. The host
  # may give an `:empty_label`, drawn inside the box while there are no items.
  defp new(opts), do: State.new(Map.merge(%{frame: %{size: {1600, 1300}}}, opts))

  defp label(graph) do
    case Scenic.Graph.get(graph, :list_selector_empty_label) do
      [%{data: text}] -> text
      [] -> nil
    end
  end

  test "an empty list draws the host's empty label inside the box" do
    graph = Renderer.render(new(%{items: [], empty_label: "Nothing here yet."}))
    assert label(graph) == "Nothing here yet."
  end

  test "a list with items draws no empty label" do
    graph = Renderer.render(new(%{items: [%{name: "Alpha", description: "1"}], empty_label: "Nothing here yet."}))
    assert label(graph) == nil
  end

  test "without an empty label an empty list draws none (the default)" do
    s = new(%{items: []})
    assert s.empty_label == nil
    assert label(Renderer.render(s)) == nil
  end

  test "items pushed in later take the empty label away" do
    s = new(%{items: [], empty_label: "Nothing here yet."})
    s = State.put_items(s, [%{name: "Alpha", description: "1"}])
    assert label(Renderer.render(s)) == nil
  end
end
