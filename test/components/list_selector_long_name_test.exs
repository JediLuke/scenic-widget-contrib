defmodule ScenicWidgets.ListSelectorLongNameTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.{State, Renderer}
  alias ScenicWidgets.MenuBar.TextHelper

  # Merlinex M-237 (F-176): a long List name in the Add to… picker, or a long
  # memex path in Open Memex, ran past its row and over the scrollbar. A row's
  # name and description are cut with an ellipsis to the room the row has.
  @long String.duplicate("Longname ", 12)
  @long_path "/tmp/merlinex_test_memex_qa_home/memex/" <> String.duplicate("W", 60)

  defp drawn(graph, id) do
    [%{data: text}] = Scenic.Graph.get(graph, id)
    text
  end

  defp width(text, size) do
    {:ok, w} = TextHelper.measure_text(text, font: :roboto, font_size: size)
    w
  end

  # The room right of the name's left edge, inside the row's fill
  defp room(%State{dimensions: dims} = s, checkable?) do
    item_w = dims.dialog_width - 40 - 2 * dims.list_padding - dims.scrollbar_width - 5
    text_x = if checkable?, do: dims.list_padding + 10 + 24, else: dims.list_padding + 10
    dims.list_padding + item_w - 10 - text_x
  end

  for checkable? <- [true, false] do
    test "a long name and description are cut to the row (checkable: #{checkable?})" do
      s =
        State.new(%{
          frame: %{size: {1600, 1300}},
          checkable: unquote(checkable?),
          items: [
            %{name: "Baking", description: "3 items", checked: true},
            %{name: @long, description: @long_path, checked: false}
          ]
        })

      graph = Renderer.render(s)
      name = drawn(graph, {:list_selector_item_name, 1})
      description = drawn(graph, {:list_selector_item_description, 1})

      assert String.ends_with?(name, "...")
      assert String.starts_with?(name, "Longname Longname")
      assert width(name, 14) <= room(s, unquote(checkable?))

      assert String.ends_with?(description, "...")
      assert String.starts_with?(description, "/tmp/merlinex_test_memex_qa_home/")
      assert width(description, 11) <= room(s, unquote(checkable?))

      assert drawn(graph, {:list_selector_item_name, 0}) == "Baking"
      assert drawn(graph, {:list_selector_item_description, 0}) == "3 items"
    end
  end
end
