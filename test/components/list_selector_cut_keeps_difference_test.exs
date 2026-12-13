defmodule ScenicWidgets.ListSelectorCutKeepsDifferenceTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.{State, Renderer}
  alias ScenicWidgets.MenuBar.TextHelper

  # Merlinex M-702 item 6 (F-619): `cut: :middle` keeps both ends of a long
  # name, so two names that differ only in the middle still read as the same
  # row twice. Rows whose middle cuts come out alike are cut around the
  # letters where their names part instead.
  @one "project-garden-shed-2026-phase-ONE-of-the-foundation-and-footings-notes"
  @two "project-garden-shed-2026-phase-TWO-of-the-foundation-and-footings-notes"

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

  defp dialog(names, opts) do
    State.new(
      Map.merge(
        %{frame: %{size: {1600, 1300}}, items: Enum.map(names, &%{name: &1})},
        opts
      )
    )
  end

  test "two names that differ only in the middle are cut around where they differ" do
    s = dialog([@one, @two, "a"], %{cut: :middle})
    graph = Renderer.render(s)
    first = drawn(graph, {:list_selector_item_name, 0})
    second = drawn(graph, {:list_selector_item_name, 1})

    assert first != second
    assert first =~ "phase-ONE"
    assert second =~ "phase-TWO"
    assert first =~ "..."
    assert width(first, 14) <= room(s)
    assert width(second, 14) <= room(s)
    assert drawn(graph, {:list_selector_item_name, 2}) == "a"
  end

  test "a long name with no look-alike keeps its middle cut" do
    s = dialog([@one, "a"], %{cut: :middle})
    graph = Renderer.render(s)
    {:truncated, middle} = TextHelper.truncate_middle(@one, room(s), font: :roboto, font_size: 14)

    assert drawn(graph, {:list_selector_item_name, 0}) == middle
  end

  test "the end cut is unchanged by look-alike rows" do
    s = dialog([@one, @two], %{})
    graph = Renderer.render(s)

    for {name, idx} <- Enum.with_index([@one, @two]) do
      {:truncated, cut} = TextHelper.truncate_text(name, room(s), font: :roboto, font_size: 14)
      assert drawn(graph, {:list_selector_item_name, idx}) == cut
    end
  end

  test "truncate_around keeps the letters around a place, with an ellipsis at each cut end" do
    {:truncated, cut} = TextHelper.truncate_around(@one, 200, 31, font_size: 14)

    assert cut =~ "ONE"
    assert String.starts_with?(cut, "...")
    assert String.ends_with?(cut, "...")
    assert width(cut, 14) <= 200
    assert TextHelper.truncate_around("short", 300, 2, font_size: 14) == {:ok, "short"}
    {:truncated, start} = TextHelper.truncate_around(@one, 200, 0, font_size: 14)
    assert String.starts_with?(start, "project")
    refute String.starts_with?(start, "...")
  end
end
