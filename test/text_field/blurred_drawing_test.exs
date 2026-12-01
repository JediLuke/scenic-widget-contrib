defmodule ScenicWidgets.TextField.BlurredDrawingTest do
  @moduledoc """
  A field that does not hold the keyboard draws no selection and no caret.

  The renderer drew whatever `state.selection` held whether or not the field
  was focused, and a blur that arrived with props (`%{editable: false,
  focused: false}`, a card leaving edit mode) left the caret primitive as it
  was, because the caret was only redrawn when the cursor moved. A card that
  had left editing kept its title or body drawn selected, sometimes with a
  caret, and a blurred search box kept its text selected (Merlinex M-311,
  F-238). The selection itself is kept: focusing the field again shows it.
  """
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Renderer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(mode, focused) do
    state =
      State.new(%{
        id: :field,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, 200}}),
        initial_text: "New TidBit",
        mode: mode,
        input_mode: :direct,
        editable: true,
        focused: focused,
        font: %{name: :ibm_plex_mono, size: 16, path: @font_path}
      })

    %{state | selection: {{1, 1}, {1, 11}}, cursor: {1, 11}, cursor_visible: true}
  end

  defp selection_rows(graph) do
    graph.primitives
    |> Map.values()
    |> Enum.flat_map(fn
      %{id: {:selection_highlight, row}} -> [row]
      _ -> []
    end)
  end

  defp caret_hidden?(graph) do
    [caret] = Scenic.Graph.get(graph, :cursor)
    Map.get(caret.styles, :hidden, false)
  end

  for mode <- [:single_line, :multi_line] do
    describe "a #{mode} field" do
      test "draws its selection and caret while focused" do
        graph = Renderer.initial_render(Scenic.Graph.build(), field(unquote(mode), true))

        assert selection_rows(graph) != []
        refute caret_hidden?(graph)
      end

      test "draws neither when it is built blurred" do
        graph = Renderer.initial_render(Scenic.Graph.build(), field(unquote(mode), false))

        assert selection_rows(graph) == []
        assert caret_hidden?(graph)
      end

      test "stops drawing both when props blur it, and draws the selection again on focus" do
        focused = field(unquote(mode), true)
        graph = Renderer.initial_render(Scenic.Graph.build(), focused)

        blurred = %{focused | focused: false, editable: false}
        graph = Renderer.update_render(graph, focused, blurred)

        assert selection_rows(graph) == [], "a blurred field draws no selection"
        assert caret_hidden?(graph), "a blurred field draws no caret"
        assert blurred.selection == focused.selection

        graph = Renderer.update_render(graph, blurred, focused)
        assert selection_rows(graph) != []
        refute caret_hidden?(graph)
      end
    end
  end
end
