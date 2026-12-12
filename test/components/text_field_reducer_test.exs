defmodule ScenicWidgets.TextField.ReducerTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  test "store-backed command codepoints are ignored" do
    state = %State{focused: true}

    for modifier <- [[:ctrl], [:meta], [:super], [:ctrl, :shift]] do
      assert nil == Reducer.input_to_buffer_action(state, {:codepoint, {"s", modifier}})
    end

    assert {:insert, "é", :at_cursor} =
             Reducer.input_to_buffer_action(state, {:codepoint, {"é", [:alt]}})
  end

  test "store-backed unmodified codepoints remain insert actions" do
    state = %State{focused: true}

    assert {:insert, "s", :at_cursor} =
             Reducer.input_to_buffer_action(state, {:codepoint, {"s", []}})
  end

  # A click on the FIRST row used to resolve to the end of the line: the
  # rows "before" it were sliced as 0..-1//1, which is every row.
  test "a click on the first row lands where it was aimed" do
    state = store_backed_field("Hello world")

    assert {1, 3} = ScenicWidgets.TextField.Renderer.display_to_source_cursor(state, {1, 3})
    assert {1, col} = State.click_to_cursor(state, {30, 10})
    assert col in 2..5, "x=30 is inside 'Hello', got column #{col}"
  end

  # An indent wider than the row hard-splits, and the second row draws the
  # indent's leftover spaces before the text (contrib 0ecae12). The caret and
  # a click used to assume those spaces were consumed by the break, so the
  # caret drew that many columns left of the text and a click in the spaces
  # went to the line's end (Merlinex M-426, F-339).
  test "an indent wider than a row: the caret and a click agree with what is drawn" do
    indent = String.duplicate(" ", 60)
    state = store_backed_field(indent <> "zZ")
    alias ScenicWidgets.TextField.Renderer

    second = Renderer.display_row_text(state, 2)
    assert String.ends_with?(second, "zZ")
    leftover = String.length(second) - 2
    assert leftover > 0, "the second row should draw spaces: #{inspect(second)}"

    # the caret after "zZ" (source column 63) is drawn after "zZ" on row 2
    assert {2, col} = Renderer.source_to_display_cursor(state, {1, 63})
    assert col == leftover + 3

    # a click in the drawn spaces of row 2 lands in the indent, not at the end
    assert {1, 61} = Renderer.display_to_source_cursor(state, {2, leftover + 1})
    assert {1, 62} = Renderer.display_to_source_cursor(state, {2, leftover + 2})

    # and every column of the line goes there and back
    for source_col <- 1..63 do
      display = Renderer.source_to_display_cursor(state, {1, source_col})
      assert {1, ^source_col} = Renderer.display_to_source_cursor(state, display)
    end
  end

  # Double-click selects the word, cursor at the word's START: the range is
  # sent end-first because the store puts its cursor at the second position.
  test "store-backed double-click selects the word with the cursor at its start" do
    state = store_backed_field("Hello world")
    click = {:cursor_button, {:btn_left, 1, [], {30, 10}}}

    assert {:click_move_cursor, clicked, {:set_cursor, {1, col}}} =
             Reducer.input_to_buffer_action(state, click)

    assert col in 2..5, "the click should land inside 'Hello', got column #{col}"

    assert {:double_click_select, _, {:select_range, {1, 6}, {1, 1}}} =
             Reducer.input_to_buffer_action(clicked, click)
  end

  defp store_backed_field(text) do
    State.new(%{
      id: :editor,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, 60}}),
      initial_text: text,
      input_mode: :store_backed,
      focused: true,
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
  end

  # The search pane's fields run in direct mode. Ctrl+V there used to paste
  # AND type a "v", because the codepoint the driver reports alongside the
  # chord was inserted as text.
  test "direct-mode command codepoints are ignored" do
    state = direct_field("ab")

    for modifier <- [[:ctrl], [:meta], [:super], [:ctrl, :shift]] do
      assert {:noop, ^state} = Reducer.process_input(state, {:codepoint, {"v", modifier}})
    end
  end

  test "direct-mode text codepoints are inserted, shifted or not" do
    state = direct_field("ab")

    assert {:event, {:text_changed, _, "abc"}, _} =
             Reducer.process_input(state, {:codepoint, {"c", []}})

    assert {:event, {:text_changed, _, "abC"}, _} =
             Reducer.process_input(state, {:codepoint, {"C", [:shift]}})

    assert {:event, {:text_changed, _, "abé"}, _} =
             Reducer.process_input(state, {:codepoint, {"é", [:alt]}})
  end

  # A host that rewrites the text (put/2 leaves the caret at the end) puts
  # the caret back where its edit happened, as a store-backed field can.
  test "direct-mode set_cursor moves the caret and typing lands there" do
    state = direct_field("see [[le and more")

    assert {:noop, moved} = Reducer.process_action(state, {:set_cursor, {1, 9}})
    assert moved.cursor == {1, 9}

    assert {:event, {:text_changed, _, "see [[leX and more"}, _} =
             Reducer.process_input(moved, {:codepoint, {"X", []}})
  end

  test "direct-mode set_cursor clamps to the text and clears the selection" do
    state = %{direct_field("abc") | selection: %{start: {1, 1}, end: {1, 3}}}

    assert {:noop, %{cursor: {1, 4}, selection: nil}} =
             Reducer.process_action(state, {:set_cursor, {1, 99}})

    assert {:noop, %{cursor: {1, 1}}} = Reducer.process_action(state, {:set_cursor, {7, 0}})
  end

  test "direct-mode Ctrl+V asks the widget for the clipboard" do
    state = direct_field("")

    assert {:event, {:clipboard_paste_requested, :query}, _} =
             Reducer.process_input(state, {:key, {:key_v, 1, [:ctrl]}})
  end

  # Merlinex F-596: a key typed within 50 ms of a field taking focus was
  # dropped, so a body typed straight after Tab started "ody". The debounce
  # stays the default (it eats the "k" of a space+k shortcut); a host whose
  # focus gestures type nothing turns it off.
  describe "codepoints right after focus" do
    test "are dropped by default, for 50 ms" do
      state = State.new(focus_data(%{}))
      assert state.focus_debounce_ms == 50
      assert is_integer(state.focus_time)
      assert {:noop, _} = Reducer.process_input(state, {:codepoint, {"B", [:shift]}})
    end

    test "land at once with focus_debounce_ms: 0" do
      state = State.new(focus_data(%{focus_debounce_ms: 0}))

      assert {:event, {:text_changed, :query, "B"}, state} =
               Reducer.process_input(state, {:codepoint, {"B", [:shift]}})

      assert {:event, {:text_changed, :query, "Bo"}, _} =
               Reducer.process_input(state, {:codepoint, {"o", []}})
    end

    test "a command chord's letter is still not typed with focus_debounce_ms: 0" do
      state = State.new(focus_data(%{focus_debounce_ms: 0}))
      assert {:noop, _} = Reducer.process_input(state, {:codepoint, {"n", [:ctrl]}})
    end

    test "land once the window has passed" do
      state = State.new(focus_data(%{}))
      state = %{state | focus_time: state.focus_time - 51}

      assert {:event, {:text_changed, :query, "B"}, _} =
               Reducer.process_input(state, {:codepoint, {"B", [:shift]}})
    end
  end

  defp focus_data(extra) do
    Map.merge(
      %{
        id: :query,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 30}}),
        initial_text: "",
        mode: :single_line,
        input_mode: :direct,
        focused: true,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      },
      extra
    )
  end

  # A focused single-line field with the cursor at the end of `text`, as the
  # search pane builds its query field.
  defp direct_field(text) do
    state =
      State.new(%{
        id: :query,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 30}}),
        initial_text: text,
        mode: :single_line,
        input_mode: :direct,
        focused: true,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      })

    # Focus is long settled: a fresh focus_time would make the reducer drop
    # EVERY codepoint for a moment, and the ignore test would pass for the
    # wrong reason.
    %{state | cursor: {1, String.length(text) + 1}, focus_time: nil}
  end

  # Merlinex F-303: one undo step per typed character, 100 kept, so Ctrl+Z
  # took a paragraph back one letter a press and never reached its start.
  @undo {:key, {:key_z, 1, [:ctrl]}}
  @redo {:key, {:key_z, 1, [:ctrl, :shift]}}

  describe "direct-mode undo of typing" do
    test "a word typed is one step; the space after it closes the step" do
      state = type(%{direct_field("ab") | undo_keys: true}, "cd ef")
      assert State.get_text(state) == "abcd ef"

      assert {:event, {:text_changed, _, "abcd "}, state} = Reducer.process_input(state, @undo)
      assert {:event, {:text_changed, _, "ab"}, state} = Reducer.process_input(state, @undo)
      assert {:noop, _} = Reducer.process_input(state, @undo)
    end

    test "500 characters typed come back to the start in a few presses" do
      words = String.duplicate("abcdefghij ", 50)
      state = type(%{direct_field("") | undo_keys: true}, words)
      assert State.get_text(state) == words

      state = Enum.reduce(1..50, state, fn _, s -> undo(s) end)
      assert State.get_text(state) == ""
    end

    test "a caret move, a delete or a selection starts a new step" do
      state = type(%{direct_field("") | undo_keys: true}, "abc")
      {:noop, moved} = Reducer.process_action(state, {:set_cursor, {1, 2}})
      state = type(moved, "X")
      assert State.get_text(state) == "aXbc"
      assert State.get_text(undo(state)) == "abc"

      state = type(%{direct_field("") | undo_keys: true}, "abc")
      {:event, _, state} = Reducer.process_input(state, {:key, {:key_backspace, 1, []}})
      state = type(state, "d")
      assert State.get_text(state) == "abd"
      assert State.get_text(undo(state)) == "ab"
      assert State.get_text(undo(undo(state))) == "abc"
    end

    test "redo after undo gives the whole run back, and typing after undo starts afresh" do
      state = type(%{direct_field("") | undo_keys: true}, "abc")
      state = undo(state)
      assert State.get_text(state) == ""
      {:event, {:text_changed, _, "abc"}, state} = Reducer.process_input(state, @redo)
      state = type(undo(state), "xy")
      assert State.get_text(undo(state)) == ""
    end

    test "after clear_history the next run is still undoable" do
      state = type(%{direct_field("") | undo_keys: true}, "abc")
      {:noop, state} = Reducer.process_action(state, :clear_history)
      state = type(state, "de")
      assert State.get_text(undo(state)) == "abc"
    end
  end

  # Merlinex F-323: one undo step per Backspace, so a held Backspace over
  # more than 100 characters could not be undone back to where it began, and
  # pushed the typing before it out of the history.
  @backspace {:key, {:key_backspace, 1, []}}
  @delete {:key, {:key_delete, 1, []}}

  describe "direct-mode undo of deleting" do
    test "a run of Backspaces is one step, and the typing before it is still there" do
      words = String.duplicate("abcdefghij ", 12)
      state = type(%{direct_field("") | undo_keys: true}, words)
      state = press(state, @backspace, 132)
      assert State.get_text(state) == ""

      state = undo(state)
      assert State.get_text(state) == words
      assert State.get_text(undo(state)) == String.duplicate("abcdefghij ", 11)
    end

    test "a run of Deletes is one step" do
      state = %{direct_field("abcdef") | undo_keys: true, cursor: {1, 2}}
      state = press(state, @delete, 3)
      assert State.get_text(state) == "aef"
      assert State.get_text(undo(state)) == "abcdef"
    end

    test "a held Backspace (repeat presses) joins the run too" do
      state = %{direct_field("abcdef") | undo_keys: true}
      state = press(state, @backspace, 1)
      state = press(state, {:key, {:key_backspace, 2, []}}, 3)
      assert State.get_text(state) == "ab"
      assert State.get_text(undo(state)) == "abcdef"
    end

    test "a caret move, typing, a Delete or Ctrl+Backspace ends a run of Backspaces" do
      state = %{direct_field("abcdef") | undo_keys: true}
      state = press(state, @backspace, 2)
      {:noop, moved} = Reducer.process_action(state, {:set_cursor, {1, 2}})
      state = press(moved, @backspace, 1)
      assert State.get_text(state) == "bcd"
      assert State.get_text(undo(state)) == "abcd"
      assert State.get_text(undo(undo(state))) == "abcdef"

      state = %{direct_field("abcdef") | undo_keys: true}
      state = state |> press(@backspace, 2) |> type("X") |> press(@backspace, 1)
      assert State.get_text(state) == "abcd"
      assert State.get_text(undo(state)) == "abcdX"
      assert State.get_text(undo(undo(state))) == "abcd"
      assert State.get_text(undo(undo(undo(state)))) == "abcdef"

      state = %{direct_field("abcdef") | undo_keys: true, cursor: {1, 4}}
      state = state |> press(@backspace, 1) |> press(@delete, 1) |> press(@backspace, 1)
      assert State.get_text(state) == "aef"
      assert State.get_text(undo(state)) == "abef"
      assert State.get_text(undo(undo(state))) == "abdef"
      assert State.get_text(undo(undo(undo(state)))) == "abcdef"

      state = %{direct_field("ab cd") | undo_keys: true}
      state = state |> press(@backspace, 1) |> press({:key, {:key_backspace, 1, [:ctrl]}}, 1)
      assert State.get_text(state) == "ab "
      assert State.get_text(undo(state)) == "ab c"
      assert State.get_text(undo(undo(state))) == "ab cd"
    end

    test "redo after undoing a run gives the whole run back" do
      state = %{direct_field("abcdef") | undo_keys: true}
      state = state |> press(@backspace, 4) |> undo()
      assert {:event, {:text_changed, _, "ab"}, _} = Reducer.process_input(state, @redo)
    end
  end

  # Merlinex F-452: Ctrl+X pushed no undo step, so after a cut Ctrl+Z skipped
  # it (or did nothing) and the text lived on only in the clipboard.
  @ctrl_a {:key, {:key_a, 1, [:ctrl]}}
  @ctrl_x {:key, {:key_x, 1, [:ctrl]}}

  describe "direct-mode undo of a cut" do
    test "Ctrl+A, Ctrl+X, Ctrl+Z brings the text back; Ctrl+Shift+Z cuts it again" do
      state = %{direct_field("quick") | undo_keys: true}
      {:noop, state} = Reducer.process_input(state, @ctrl_a)
      assert {:event, {:clipboard_cut, :query, "quick"}, state} =
               Reducer.process_input(state, @ctrl_x)

      assert State.get_text(state) == ""
      assert {:event, {:text_changed, _, "quick"}, state} = Reducer.process_input(state, @undo)
      assert {:event, {:text_changed, _, ""}, _} = Reducer.process_input(state, @redo)
    end

    test "a cut right after typing is its own step, and Edit → Cut is the same" do
      state = type(%{direct_field("ab") | undo_keys: true}, "cd")
      state =
        Enum.reduce(1..3, state, fn _, s ->
          {_, s} = Reducer.process_input(s, {:key, {:key_left, 1, [:shift]}})
          s
        end)

      {:event, {:clipboard_cut, :query, "bcd"}, state} = Reducer.process_action(state, :cut)
      assert State.get_text(state) == "a"
      assert State.get_text(undo(state)) == "abcd"
      assert State.get_text(undo(undo(state))) == "ab"
    end
  end

  defp press(state, key, n) do
    Enum.reduce(1..n, state, fn _, s ->
      {:event, {:text_changed, _, _}, s} = Reducer.process_input(s, key)
      s
    end)
  end

  defp type(state, text) do
    text
    |> String.graphemes()
    |> Enum.reduce(state, fn char, s ->
      {:event, {:text_changed, _, _}, s} = Reducer.process_input(s, {:codepoint, {char, []}})
      s
    end)
  end

  defp undo(state) do
    {:event, {:text_changed, _, _}, state} = Reducer.process_input(state, @undo)
    state
  end

  test "store-backed undo and redo use canonical bindings" do
    state = %State{focused: true}

    assert :undo = Reducer.input_to_buffer_action(state, {:key, {:key_z, 1, [:ctrl]}})
    assert :redo = Reducer.input_to_buffer_action(state, {:key, {:key_z, 1, [:ctrl, :shift]}})
    assert nil == Reducer.input_to_buffer_action(state, {:key, {:key_u, 1, [:ctrl]}})
    assert nil == Reducer.input_to_buffer_action(state, {:key, {:key_r, 1, [:ctrl]}})
  end

  test "Shift+Tab emits unindent using the configured tab stop" do
    state = %State{focused: true, tab_width: 6}
    assert {:unindent, 6} = Reducer.input_to_buffer_action(state, {:key, {:key_tab, 1, [:shift]}})

    assert {:insert, "\t", :at_cursor} =
             Reducer.input_to_buffer_action(state, {:key, {:key_tab, 1, []}})
  end

  # Merlinex F-489: at a line's start Ctrl+Backspace, and at a line's end
  # Ctrl+Delete, found no word on the caret's line and did nothing. Like
  # gedit or a browser textarea they now take the line break, as the plain
  # key does there; mid-line they still take a word.
  describe "Ctrl+Backspace and Ctrl+Delete at a line boundary" do
    defp multi_line_field(text, cursor) do
      state = direct_field(text)
      %{state | mode: :multi_line, lines: String.split(text, "\n"), cursor: cursor, undo_keys: true}
    end

    test "Ctrl+Backspace at a line's start joins it onto the line above" do
      state = multi_line_field("alpha beta\ngamma", {2, 1})

      assert {:event, {:text_changed, :query, "alpha betagamma"}, state} =
               Reducer.process_input(state, {:key, {:key_backspace, 1, [:ctrl]}})

      assert state.cursor == {1, 11}
      assert State.get_text(undo(state)) == "alpha beta\ngamma"
    end

    test "Ctrl+Delete at a line's end joins the line below onto it" do
      state = multi_line_field("alpha beta\ngamma", {1, 11})

      assert {:event, {:text_changed, :query, "alpha betagamma"}, state} =
               Reducer.process_input(state, {:key, {:key_delete, 1, [:ctrl]}})

      assert state.cursor == {1, 11}
      assert State.get_text(undo(state)) == "alpha beta\ngamma"
    end

    test "at the text's very start and end they still do nothing" do
      state = multi_line_field("alpha\nbeta", {1, 1})

      assert {:event, {:text_changed, :query, "alpha\nbeta"}, _} =
               Reducer.process_input(state, {:key, {:key_backspace, 1, [:ctrl]}})

      state = multi_line_field("alpha\nbeta", {2, 5})

      assert {:event, {:text_changed, :query, "alpha\nbeta"}, _} =
               Reducer.process_input(state, {:key, {:key_delete, 1, [:ctrl]}})
    end

    test "mid-line they still take a word, not the line break" do
      state = multi_line_field("alpha beta\ngamma delta", {2, 7})

      assert {:event, {:text_changed, :query, "alpha beta\ndelta"}, _} =
               Reducer.process_input(state, {:key, {:key_backspace, 1, [:ctrl]}})

      state = multi_line_field("alpha beta\ngamma", {1, 1})

      assert {:event, {:text_changed, :query, "beta\ngamma"}, _} =
               Reducer.process_input(state, {:key, {:key_delete, 1, [:ctrl]}})
    end
  end

end
