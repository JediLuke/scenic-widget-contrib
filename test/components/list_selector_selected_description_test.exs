defmodule ScenicWidgets.ListSelectorSelectedDescriptionTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.{State, Renderer}

  # Merlinex M-246: the selected row's description was drawn in the muted
  # grey every row uses, on the blue selection fill, where it could hardly be
  # read. The selected row draws it in a light colour of its own.
  defp state do
    s =
      State.new(%{
        frame: %{size: {1600, 1300}},
        items: [
          %{name: "Alpha", description: "2 items"},
          %{name: "Beta", description: "5 items"}
        ]
      })

    %{s | selected_index: 1}
  end

  defp fill(graph, idx) do
    [%{styles: %{fill: {:color, rgba}}}] =
      Scenic.Graph.get(graph, {:list_selector_item_description, idx})

    rgba
  end

  test "the selected row's description reads on the selection fill; the others stay muted" do
    s = state()
    graph = Renderer.render(s)

    assert fill(graph, 1) == Scenic.Color.to_rgba(s.theme.item_description_selected)
    assert fill(graph, 0) == Scenic.Color.to_rgba(s.theme.item_description)
    refute s.theme.item_description_selected == s.theme.item_description
  end

  test "a host's theme can set the selected description colour" do
    s = State.new(%{frame: %{size: {1600, 1300}}, items: [], theme: %{item_description_selected: {1, 2, 3}}})
    assert s.theme.item_description_selected == {1, 2, 3}
  end
end
