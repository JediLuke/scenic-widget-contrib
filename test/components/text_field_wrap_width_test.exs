defmodule ScenicWidgets.TextField.WrapWidthTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{State, Wrapping}

  # A host that draws a field's text read-only beside it (Merlinex's card in
  # view mode, M-646) starts its rows at `text_padding/0` and wraps them at
  # `wrap_width/1`, so the text does not re-flow when the field takes over.
  # These pin the two numbers to what the field itself does.

  test "the field wraps a long line where Wrapping.word does at wrap_width/1" do
    for width <- [500, 913], line <- [String.duplicate("abcdefghij", 100), prose()] do
      state = field(line, width)
      rows = line |> Wrapping.word(State.wrap_width(width), &State.string_width(state, &1)) |> length()

      assert rows > 1
      assert State.caret_row(state).content_height == rows * 20 + 10
    end
  end

  test "a press at text_padding/0 lands before the first character" do
    state = field("abcdef", 500)
    assert {1, 1} = State.click_to_cursor(state, {State.text_padding() + 1, 10})
    assert {1, 2} = State.click_to_cursor(state, {State.text_padding() + 1.2 * State.char_width(state), 10})
  end

  defp prose, do: String.duplicate("the quick brown fox jumps over a lazy dog ", 12)

  defp field(text, width) do
    State.new(%{
      id: :body_field,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {width, 1000}}),
      initial_text: text,
      wrap_mode: :word,
      initial_cursor: {1, String.length(text) + 1},
      mode: :multi_line,
      input_mode: :direct,
      editable: true,
      focused: true,
      font: %{
        name: :ibm_plex_mono,
        size: 20,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
  end
end
