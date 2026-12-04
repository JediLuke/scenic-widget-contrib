defmodule ScenicWidgets.TextField.WrapCaretAffinityTest do
  # A word too long for a row wraps by character, with no space at the
  # break, so one source position is both the end of a row and the start of
  # the next. Home on the later row put the caret there, but the caret was
  # DRAWN at the earlier row's end, where End on that row also draws it
  # (Merlinex M-604, F-500). The row Home / Up / Down land on is kept with
  # the cursor (`goal_display_col`); the caret is drawn on that row.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, Renderer, State}

  # One unbroken 100-character word: several character-wrapped rows in 420 px.
  @word String.duplicate("0123456789", 10)

  defp key(state, name, mods \\ []) do
    {_, new_state} = Reducer.process_input(state, {:key, {name, 1, mods}})
    new_state
  end

  defp field(text) do
    State.new(%{
      id: :body,
      mode: :multi_line,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {420, 400}}),
      input_mode: :direct,
      initial_text: text,
      wrap_mode: :word,
      focused: true,
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
  end

  defp at_last_row_end do
    state = field("head\n" <> @word)
    rows = Renderer.display_row_count(state)
    assert rows >= 4, "the word must wrap by character onto 3+ rows"
    {key(state, :key_end, [:ctrl]), rows}
  end

  test "Home on a character-wrapped row draws the caret at that row's start" do
    {state, rows} = at_last_row_end()
    home = key(state, :key_home)

    assert Renderer.caret_display_cursor(home) == {rows, 1}
    assert State.caret_row(home).y == State.caret_row(key(home, :key_up) |> key(:key_down)).y
  end

  test "End on the row above still draws the caret at that row's end" do
    {state, rows} = at_last_row_end()
    finish = state |> key(:key_home) |> key(:key_up) |> key(:key_end)
    row_text = Renderer.display_row_text(finish, rows - 1)

    assert Renderer.caret_display_cursor(finish) == {rows - 1, String.length(row_text) + 1}
  end

  test "Home and End across the break are two drawn places, one source position" do
    {state, rows} = at_last_row_end()
    home = key(state, :key_home)
    finish = home |> key(:key_up) |> key(:key_end)

    assert home.cursor == finish.cursor
    assert Renderer.caret_display_cursor(home) != Renderer.caret_display_cursor(finish)
    assert {^rows, 1} = Renderer.caret_display_cursor(home)
  end

  test "Down from a row's start onto a character-wrapped row draws on that row" do
    {state, rows} = at_last_row_end()
    down = state |> key(:key_home) |> key(:key_up) |> key(:key_home) |> key(:key_down)

    assert Renderer.caret_display_cursor(down) == {rows, 1}
  end

  test "a typed character forgets the row: it goes in at the source position" do
    {state, rows} = at_last_row_end()
    home = key(state, :key_home)
    # focus_time nil: past the focus debounce, as a user typing later is.
    {:event, _, typed} = Reducer.process_input(%{home | focus_time: nil}, {:codepoint, {"Z", []}})

    assert typed.lines != home.lines, "Z must have gone in"

    assert Renderer.caret_display_cursor(typed) == Renderer.source_to_display_cursor(typed, typed.cursor)
    assert {^rows, _} = Renderer.caret_display_cursor(typed)
  end

  test "a remembered row whose start is no longer the cursor is not trusted" do
    # A reflow (a resize) with the cursor unmoved can leave the remembered
    # row stale: the caret then stays where the mapping puts it.
    {state, _rows} = at_last_row_end()
    {row, col} = mapped = Renderer.source_to_display_cursor(state, state.cursor)
    assert col > 1, "the cursor must sit inside its row, not at a break"
    stale = %{state | goal_display_col: {state.cursor, {row + 1, 1}}}

    assert Renderer.caret_display_cursor(stale) == mapped
  end

  test "Home's row stays drawn while a resize keeps the break where it was" do
    {state, rows} = at_last_row_end()
    home = key(state, :key_home)
    wider = %{home | frame: Widgex.Frame.new(%{pin: {0, 0}, size: {421, 400}})}

    assert Renderer.caret_display_cursor(wider) == {rows, 1}
  end

  # A press at the left edge of display row `row` (the field's local space:
  # the text starts 10 px in; rows are drawn 4 px down).
  defp press_row_start(state, row), do: press(state, row, 10)

  defp press(state, row, x) do
    y = (row - 1) * State.line_height(state) + 4 + div(State.line_height(state), 2)
    pressed = Reducer.process_input(state, {:cursor_button, {:btn_left, 1, [], {x, y}}}) |> elem_state()
    Reducer.process_input(pressed, {:cursor_button, {:btn_left, 0, [], {x, y}}}) |> elem_state()
  end

  defp elem_state(result), do: elem(result, tuple_size(result) - 1)

  test "a click at a character-wrapped row's start draws the caret there" do
    # Merlinex M-612, F-508: the click put the cursor right but the caret
    # was drawn at the end of the row above.
    {state, rows} = at_last_row_end()
    clicked = press_row_start(state, rows)

    assert clicked.cursor == key(state, :key_home).cursor
    assert Renderer.caret_display_cursor(clicked) == {rows, 1}
  end

  test "a click into an unfocused field at a character-wrapped row's start draws it there" do
    {state, rows} = at_last_row_end()
    clicked = press_row_start(%{state | focused: false}, rows)

    assert clicked.focused
    assert Renderer.caret_display_cursor(clicked) == {rows, 1}
  end

  test "a click at the row above's end still draws the caret at that end" do
    {state, rows} = at_last_row_end()
    above = rows - 1
    row_text = Renderer.display_row_text(state, above)
    clicked = press(state, above, 415)

    assert Renderer.caret_display_cursor(clicked) == {above, String.length(row_text) + 1}
  end

  defp shift_press(state, row, x) do
    y = (row - 1) * State.line_height(state) + 4 + div(State.line_height(state), 2)

    pressed =
      Reducer.process_input(state, {:cursor_button, {:btn_left, 1, [:shift], {x, y}}})
      |> elem_state()

    Reducer.process_input(pressed, {:cursor_button, {:btn_left, 0, [:shift], {x, y}}})
    |> elem_state()
  end

  test "a Shift+click at a character-wrapped row's start draws the caret there" do
    # Merlinex M-616, F-512: the selection was right but the caret was drawn
    # at the end of the row above, as a plain click's was before M-612.
    {state, rows} = at_last_row_end()
    anchor = state.cursor
    clicked = shift_press(state, rows, 10)

    assert clicked.cursor == key(state, :key_home).cursor
    assert clicked.selection == {anchor, clicked.cursor}
    assert Renderer.caret_display_cursor(clicked) == {rows, 1}
  end

  test "a Shift+click at the row above's end still draws the caret at that end" do
    {state, rows} = at_last_row_end()
    above = rows - 1
    row_text = Renderer.display_row_text(state, above)
    clicked = shift_press(state, above, 415)

    assert Renderer.caret_display_cursor(clicked) == {above, String.length(row_text) + 1}
  end
end
