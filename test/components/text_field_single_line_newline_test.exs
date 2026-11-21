defmodule ScenicWidgets.TextField.SingleLineNewlineTest do
  # QA B-344: a one-line field keeps a newline in its text as a character of
  # its one line (the Save As name box given a file name holding one), drawn
  # and measured as `␊`. Split, the name was two lines drawn on top of each
  # other and editing reached only the first.
  use ExUnit.Case, async: true
  alias ScenicWidgets.TextField.{Renderer, State}
  alias Scenic.Graph
  alias Widgex.Frame

  defp state(text, mode) do
    State.new(%{
      id: :name,
      frame: Frame.new(%{pin: {0, 0}, size: {500, 40}}),
      initial_text: text,
      mode: mode,
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
    |> Map.put(:focused, true)
    |> Renderer.prepare_display_cache()
  end

  test "a one-line field keeps a newline inside its one line" do
    assert state("zq\nb.txt", :single_line).lines == ["zq\nb.txt"]
    assert state("zq\nb.txt", :multi_line).lines == ["zq", "b.txt"]
  end

  test "the newline is drawn as ␊ on the one line" do
    graph = Renderer.initial_render(Graph.build(), state("zq\nb.txt", :single_line))

    assert [%{data: "zq␊b.txt"}] = Graph.get(graph, {:text_line, 1})
    assert [] = Graph.get(graph, {:text_line, 2})
  end

  # QA B-345: a paste is the other way a newline gets into the field.
  test "a paste holding a newline stays on the one line, the caret after it" do
    st = state("ab", :single_line) |> Map.put(:cursor, {1, 2})

    assert {:event, _, pasted} =
             ScenicWidgets.TextField.Reducer.process_action(st, {:insert_text, "x\ny"})

    assert pasted.lines == ["ax\nyb"]
    assert pasted.cursor == {1, 5}

    assert {:event, _, multi} =
             ScenicWidgets.TextField.Reducer.process_action(
               state("ab", :multi_line) |> Map.put(:cursor, {1, 2}),
               {:insert_text, "x\ny"}
             )

    assert multi.lines == ["ax", "yb"]
  end

  test "a selection over the newline is as wide as the drawn ␊" do
    st = state("zq\nb.txt", :single_line) |> Map.put(:selection, {{1, 1}, {1, 5}})
    graph = Renderer.initial_render(Graph.build(), st)

    assert State.string_width(st, "zq\nb") == State.string_width(st, "zq␊b")
    [%{data: {w, _h}}] = Graph.get(graph, {:selection_highlight, 1})
    assert_in_delta w, State.string_width(st, "zq␊b"), 0.01
  end
end
