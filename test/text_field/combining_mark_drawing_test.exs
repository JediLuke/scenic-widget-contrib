defmodule ScenicWidgets.TextField.CombiningMarkDrawingTest do
  @moduledoc """
  Decomposed text (a letter followed by a combining mark, NFD: "e" + U+0301)
  is drawn composed, so the mark sits over its letter.

  The driver draws text codepoint by codepoint without shaping, so a
  combining mark was drawn at the pen position after its letter, about half
  a cell to the right ("cafe´"), and a font without the mark's glyph drew a
  box (Merlinex M-621, F-517). The field draws each line normalised to NFC;
  what it holds, stores and reports (the text, the caret, the semantic
  content) stays as typed.
  """
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Renderer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
  @nfd "café ño"
  @nfc "café ño"

  defp field(mode, text) do
    State.new(%{
      id: :field,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, 200}}),
      initial_text: text,
      mode: mode,
      input_mode: :direct,
      editable: true,
      focused: true,
      font: %{name: :ibm_plex_mono, size: 16, path: @font_path}
    })
  end

  defp drawn_texts(graph) do
    graph.primitives
    |> Map.values()
    |> Enum.flat_map(fn
      %{module: Scenic.Primitive.Text, data: text} = p ->
        if Map.get(p.styles, :hidden, false), do: [], else: [text]

      _ ->
        []
    end)
  end

  for mode <- [:multi_line, :single_line] do
    test "a #{mode} field draws a decomposed line composed and keeps its text decomposed" do
      state = field(unquote(mode), @nfd)
      graph = Renderer.initial_render(Scenic.Graph.build(), state)

      assert @nfc in drawn_texts(graph)
      refute @nfd in drawn_texts(graph)
      assert State.get_text(state) == @nfd
      [semantic] = Scenic.Graph.get(graph, :semantic_content)
      assert semantic.data == @nfd
    end
  end

  test "a line redrawn after an edit is drawn composed" do
    old = field(:multi_line, "x")
    graph = Renderer.initial_render(Scenic.Graph.build(), old)
    new = field(:multi_line, @nfd)
    graph = Renderer.update_render(graph, old, new)

    assert @nfc in drawn_texts(graph)
    refute @nfd in drawn_texts(graph)
  end
end
