defmodule ScenicWidgets.ListSelectorMiddleCutTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.{State, Renderer}
  alias ScenicWidgets.MenuBar.TextHelper

  # Merlinex M-702 item 4 (F-608): a card's "+N" Tags dialog cut each long tag
  # at its end, so two tags that differ only at the end read the same row
  # twice. `cut: :middle` keeps both ends of a row's name; the default end cut
  # is left as it was for every other host.
  @stem "garden-shed-rebuild-notes-for-spring-twenty-twenty-seven-foundation-part-"

  defp drawn(graph, id) do
    [%{data: text}] = Scenic.Graph.get(graph, id)
    text
  end

  defp width(text, size) do
    {:ok, w} = TextHelper.measure_text(text, font: :roboto, font_size: size)
    w
  end

  defp room(%State{dimensions: dims}) do
    item_w = dims.dialog_width - 40 - 2 * dims.list_padding - dims.scrollbar_width - 5
    text_x = dims.list_padding + 10
    dims.list_padding + item_w - 10 - text_x
  end

  defp dialog(opts) do
    State.new(
      Map.merge(
        %{
          frame: %{size: {1600, 1300}},
          items: [%{name: @stem <> "1"}, %{name: @stem <> "2"}, %{name: "a"}]
        },
        opts
      )
    )
  end

  test "cut: :middle keeps each long name's end, so names that start alike differ" do
    s = dialog(%{cut: :middle})
    graph = Renderer.render(s)
    first = drawn(graph, {:list_selector_item_name, 0})
    second = drawn(graph, {:list_selector_item_name, 1})

    assert first != second
    assert String.ends_with?(first, "part-1")
    assert String.ends_with?(second, "part-2")
    assert String.starts_with?(first, "garden-shed")
    assert first =~ "..."
    assert width(first, 14) <= room(s)
    assert width(second, 14) <= room(s)
    assert drawn(graph, {:list_selector_item_name, 2}) == "a"
  end

  test "without cut: a long name is still cut at its end" do
    s = dialog(%{})
    graph = Renderer.render(s)
    first = drawn(graph, {:list_selector_item_name, 0})

    assert String.ends_with?(first, "...")
    assert first == drawn(graph, {:list_selector_item_name, 1})
    assert width(first, 14) <= room(s)
  end

  test "truncate_middle leaves a text that fits alone" do
    assert TextHelper.truncate_middle("short", 300, font_size: 14) == {:ok, "short"}
  end
end
