defmodule ScenicWidgets.TextField.HomeEndRowTest do
  # Under word wrap Up/Down move by the drawn row, but Home and End went to
  # the ends of the whole source line (the paragraph), so on a paragraph's
  # middle row they sent the caret rows away (Merlinex M-598, F-494). Now
  # they go to the start and end of the row the caret is on, as in a browser
  # textarea or GTK's TextView; Shift selects to there. A field that does not
  # wrap keeps line ends.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, Renderer, State}

  # 40 seven-letter words: about 280 characters, several rows in 420 px.
  @paragraph Enum.map_join(1..40, " ", &"w#{String.pad_leading("#{&1}", 2, "0")}xyz")

  defp key(state, name, mods \\ []) do
    {_, new_state} = Reducer.process_input(state, {:key, {name, 1, mods}})
    new_state
  end

  defp field(text, wrap_mode) do
    State.new(%{
      id: :body,
      mode: :multi_line,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {420, 400}}),
      input_mode: :direct,
      initial_text: text,
      wrap_mode: wrap_mode,
      focused: true,
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
  end

  # The caret on the paragraph's second drawn row, a few columns in.
  defp on_middle_row do
    state = field("title line\n" <> @paragraph, :word)
    assert Renderer.display_row_count(state) >= 4, "the paragraph must wrap to 3+ rows"

    state |> key(:key_down) |> key(:key_down) |> key(:key_right) |> key(:key_right)
  end

  defp display(state), do: Renderer.source_to_display_cursor(state, state.cursor)

  test "Home goes to the start of the caret's drawn row, not of the paragraph" do
    state = on_middle_row()
    {row, col} = display(state)
    assert row == 3 and col == 3

    home = key(state, :key_home)

    assert display(home) == {3, 1}
    assert {2, source_col} = home.cursor
    assert source_col > 1
    assert home.selection == nil
  end

  test "End goes to the end of the caret's drawn row, not of the paragraph" do
    state = on_middle_row()
    row_text = Renderer.display_row_text(state, 3)

    finish = key(state, :key_end)

    assert display(finish) == {3, String.length(row_text) + 1}
    assert {2, source_col} = finish.cursor
    assert source_col < String.length(@paragraph) + 1
  end

  test "Down after End goes on to the next row; Home there stays on it" do
    state = on_middle_row() |> key(:key_end) |> key(:key_down)
    assert {4, _} = display(state)

    assert display(key(state, :key_home)) == {4, 1}
  end

  test "Shift+Home and Shift+End select to the row's ends" do
    state = on_middle_row()
    start = state.cursor

    to_start = key(state, :key_home, [:shift])
    assert to_start.selection == {start, to_start.cursor}
    assert display(to_start) == {3, 1}

    to_end = key(state, :key_end, [:shift])
    assert to_end.selection == {start, to_end.cursor}
    assert {3, _} = display(to_end)
    assert to_end.cursor == key(state, :key_end).cursor
  end

  test "on the paragraph's first and last rows Home and End meet its own ends" do
    state = field("title line\n" <> @paragraph, :word) |> key(:key_down) |> key(:key_right)
    assert key(state, :key_home).cursor == {2, 1}

    last = Enum.reduce(1..20, state, fn _, acc -> key(acc, :key_down) end)
    assert display(last) |> elem(0) == Renderer.display_row_count(state)
    assert key(last, :key_end).cursor == {2, String.length(@paragraph) + 1}
  end

  test "a field that does not wrap keeps Home and End on the line's ends" do
    state = %{field("title line\n" <> @paragraph, :none) | cursor: {2, 100}}

    assert key(state, :key_home).cursor == {2, 1}
    assert key(state, :key_end).cursor == {2, String.length(@paragraph) + 1}
  end
end
