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

  # Triple-click selects the whole line with its line break (the caret at the
  # start of the next line); on the last line, to its end. It used to select
  # nothing: the double-click forgot the click, so the third was a plain one
  # (QA B-070).
  test "store-backed triple-click selects the line" do
    click = {:cursor_button, {:btn_left, 1, [], {30, 10}}}

    triple = fn state ->
      {:click_move_cursor, once, _} = Reducer.input_to_buffer_action(state, click)
      {:double_click_select, twice, _} = Reducer.input_to_buffer_action(once, click)
      Reducer.input_to_buffer_action(twice, click)
    end

    assert {:double_click_select, after_three, {:select_range, {1, 1}, {2, 1}}} =
             triple.(store_backed_field("Hello world\nsecond"))

    assert {:double_click_select, _, {:select_range, {1, 1}, {1, 12}}} =
             triple.(store_backed_field("Hello world"))

    # A fourth click starts over as a single click.
    assert {:click_move_cursor, _, {:set_cursor, _}} =
             Reducer.input_to_buffer_action(after_three, click)
  end

  # Shift+click extends the selection from the caret (or the selection's
  # anchor, which the store keeps) to the click. It used to be a plain click
  # (QA B-069). It starts no drag, and a Shift+click right after a click on
  # the same spot is not a double click.
  test "store-backed Shift+click selects to the clicked position" do
    state = store_backed_field("Hello world")
    click = {:cursor_button, {:btn_left, 1, [], {30, 10}}}
    shift_click = {:cursor_button, {:btn_left, 1, [:shift], {30, 10}}}

    assert {:click_move_cursor, shifted, {:select_to, {1, col}}} =
             Reducer.input_to_buffer_action(state, shift_click)

    assert col in 2..5, "the Shift+click should land inside 'Hello', got column #{col}"
    assert shifted.focused and shifted.text_drag == nil

    {:click_move_cursor, clicked, {:set_cursor, _}} = Reducer.input_to_buffer_action(state, click)

    assert {:click_move_cursor, _, {:select_to, {1, ^col}}} =
             Reducer.input_to_buffer_action(clicked, shift_click)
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

  # QA Q-003: Save As selects the stem of the prefilled name, so typing
  # replaces `notes` and keeps `.txt`.
  test "a range initial_selection is replaced by the first character typed" do
    state =
      State.new(%{
        id: :filename_input,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 30}}),
        initial_text: "notes.txt",
        initial_cursor: {1, 6},
        initial_selection: {{1, 1}, {1, 6}},
        mode: :single_line,
        input_mode: :direct,
        focused: true,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      })

    assert state.selection == {{1, 1}, {1, 6}}

    assert {:event, {:text_changed, _, "m.txt"}, _} =
             Reducer.process_input(%{state | focus_time: nil}, {:codepoint, {"m", []}})
  end

  # QA B-172: Shift+Home / Shift+End matched no clause in a one-line field.
  test "direct-mode Shift+Home and Shift+End select to the line's ends" do
    state = %{direct_field("abcd") | cursor: {1, 3}}

    assert {:noop, %{cursor: {1, 1}, selection: {{1, 3}, {1, 1}}}} =
             Reducer.process_input(state, {:key, {:key_home, 1, [:shift]}})

    assert {:noop, %{cursor: {1, 5}, selection: {{1, 3}, {1, 5}}}} =
             Reducer.process_input(state, {:key, {:key_end, 1, [:shift]}})
  end

  # QA B-173: Ctrl on the arrows was ignored in a one-line field.
  test "direct-mode Ctrl+arrows step a word, with Shift selecting it" do
    state = %{direct_field("foo bar baz") | cursor: {1, 6}}

    assert {:noop, %{cursor: {1, 5}, selection: nil}} =
             Reducer.process_input(state, {:key, {:key_left, 1, [:ctrl]}})

    assert {:noop, %{cursor: {1, 9}, selection: nil}} =
             Reducer.process_input(state, {:key, {:key_right, 1, [:ctrl]}})

    assert {:noop, %{cursor: {1, 5}, selection: {{1, 6}, {1, 5}}}} =
             Reducer.process_input(state, {:key, {:key_left, 1, [:ctrl, :shift]}})
  end

  test "direct-mode Ctrl+V asks the widget for the clipboard" do
    state = direct_field("")

    assert {:event, {:clipboard_paste_requested, :query}, _} =
             Reducer.process_input(state, {:key, {:key_v, 1, [:ctrl]}})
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

  test "store-backed undo and redo use canonical bindings" do
    state = %State{focused: true}

    assert :undo = Reducer.input_to_buffer_action(state, {:key, {:key_z, 1, [:ctrl]}})
    assert :redo = Reducer.input_to_buffer_action(state, {:key, {:key_z, 1, [:ctrl, :shift]}})
    # Ctrl+Y is Redo too, as in Sublime on Linux/Windows (QA Q-007).
    assert :redo = Reducer.input_to_buffer_action(state, {:key, {:key_y, 1, [:ctrl]}})
    assert nil == Reducer.input_to_buffer_action(state, {:key, {:key_u, 1, [:ctrl]}})
    assert nil == Reducer.input_to_buffer_action(state, {:key, {:key_r, 1, [:ctrl]}})
  end

  test "Shift+Tab emits unindent using the configured tab stop" do
    state = %State{focused: true, tab_width: 6}
    assert {:unindent, 6} = Reducer.input_to_buffer_action(state, {:key, {:key_tab, 1, [:shift]}})

    assert {:insert, "\t", :at_cursor} =
             Reducer.input_to_buffer_action(state, {:key, {:key_tab, 1, []}})
  end

  # QA B-082: the word test was ASCII `\w`, so a double-click on `ï` selected
  # `na` of `naïve`, and CJK selected nothing.
  test "double-click word boundaries include non-ASCII letters" do
    state = %State{lines: ["café naïve résumé", "漢字かなカナ wide", "café ok"]}

    assert State.word_boundaries_at(state, {1, 8}) == {6, 11}
    assert State.word_boundaries_at(state, {1, 13}) == {12, 18}
    assert State.word_boundaries_at(state, {2, 1}) == {1, 7}
    assert State.word_boundaries_at(state, {3, 2}) == {1, 5}
  end

  # QA B-114: Ctrl+End then typing left the last line cut by the bottom edge.
  # Following the cursor down stopped once the row's BASELINE reached the
  # bottom, but the caret's foot and the descenders hang below it.
  test "following the cursor down shows the whole row and the content's bottom air" do
    text = Enum.map_join(1..100, "\n", &"line #{&1} gjpqy")

    state =
      %{store_backed_field(text) | cursor: {100, 1}}
      |> Reducer.update_scroll_content_size()
      |> State.ensure_cursor_visible()

    line_height = State.line_height(state)
    row_bottom = 100 * line_height + div(line_height, 4)

    assert row_bottom <= state.scroll.offset_y + state.frame.size.height,
           "the last row's descenders are below the view (offset #{state.scroll.offset_y})"

    assert state.scroll.offset_y == Widgex.Scroll.ScrollState.max_offset_y(state.scroll),
           "Ctrl+End should land on the bottom of the scroll range"
  end

  # QA B-307: a row wider than the view brings the horizontal scrollbar (10 px
  # track + 2 px padding) over the frame's foot; it ate the bottom air, so the
  # caret row at the bottom (Down, PageDown, Ctrl+End) sat half under it.
  test "following the cursor down clears the horizontal scrollbar" do
    text =
      "wide " <>
        String.duplicate("gjpqy ", 200) <>
        "\n" <> Enum.map_join(2..100, "\n", &"line #{&1} gjpqy")

    bar = 12

    for {cursor, what} <- [{{50, 1}, "a mid-document row"}, {{100, 1}, "the last row"}] do
      # An editor as Quillex builds it: no wrapping, so it scrolls sideways.
      state =
        State.new(%{
          id: :editor,
          frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, 300}}),
          initial_text: text,
          input_mode: :store_backed,
          wrap_mode: :none,
          focused: true,
          font: %{
            name: :ibm_plex_mono,
            size: 16,
            path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
          }
        })

      state =
        %{state | cursor: cursor}
        |> Reducer.update_scroll_content_size()
        |> State.ensure_cursor_visible()

      assert Widgex.Scroll.ScrollState.scrollable_x?(state.scroll), "setup: no sideways overflow"
      line_height = State.line_height(state)
      row_bottom = elem(cursor, 0) * line_height + div(line_height, 4)

      assert row_bottom <= state.scroll.offset_y + state.frame.size.height - bar,
             "#{what}: its descenders are under the scrollbar (offset #{state.scroll.offset_y})"
    end
  end

  # QA B-309: End on a line wider than the view scrolled until the caret was
  # 10 px from the right edge, inside the vertical scrollbar's 12 px.
  test "following the cursor right clears the vertical scrollbar" do
    text =
      "wide " <>
        String.duplicate("gjpqy ", 200) <> "\n" <> Enum.map_join(2..100, "\n", &"line #{&1}")

    state =
      State.new(%{
        id: :editor,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, 300}}),
        initial_text: text,
        input_mode: :store_backed,
        wrap_mode: :none,
        focused: true,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      })

    line_end = String.length(hd(String.split(text, "\n"))) + 1

    state =
      %{state | cursor: {1, line_end}}
      |> Reducer.update_scroll_content_size()
      |> State.ensure_cursor_visible()

    assert Widgex.Scroll.ScrollState.scrollable_y?(state.scroll), "setup: no vertical overflow"
    caret_x = State.string_width(state, hd(String.split(text, "\n"))) + State.text_x_offset(state)
    caret_right = caret_x - state.scroll.offset_x + 2

    assert caret_right <= state.frame.size.width - 12,
           "the caret ends at #{caret_right}, under the scrollbar (frame #{state.frame.size.width})"
  end

  test "a one-line field never scrolls vertically to follow its cursor" do
    state =
      State.new(%{
        id: :query,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 20}}),
        initial_text: "gjpqy",
        mode: :single_line,
        input_mode: :direct,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      })

    assert State.ensure_cursor_visible(%{state | cursor: {1, 6}}).scroll.offset_y == 0
  end

  # A drag-select whose pointer left the view (QA B-081) moved the selection's
  # end onto lines below (or above) the view, but the view never followed: the
  # store's echo carries the cursor the drag already set, so it scrolled nothing.
  describe "drag-selecting past the edge of the view" do
    defp dragging(state, from) do
      %{state | cursor: from, text_drag: true, text_drag_start: from}
    end

    defp assert_cursor_row_visible(%State{cursor: {line, _}} = state) do
      line_height = State.line_height(state)
      top = state.scroll.offset_y
      bottom = top + state.frame.size.height

      assert (line - 1) * line_height >= top and line * line_height <= bottom,
             "caret on line #{line} is outside the view #{top}..#{bottom}"
    end

    test "below the bottom edge scrolls the selection's end into view" do
      text = Enum.map_join(1..100, "\n", &"line #{&1}")
      state = store_backed_field(text) |> Reducer.update_scroll_content_size() |> dragging({1, 1})

      assert {:drag_select, moved, {:select_range, {1, 1}, {line, _} = to}} =
               Reducer.input_to_buffer_action(state, {:cursor_pos, {60, 100}})

      assert line > 3 and moved.cursor == to
      assert moved.scroll.offset_y > 0, "the view did not follow the drag down"
      assert_cursor_row_visible(moved)
    end

    test "above the top edge scrolls the selection's end into view" do
      text = Enum.map_join(1..100, "\n", &"line #{&1}")

      state =
        %{store_backed_field(text) | cursor: {50, 1}}
        |> Reducer.update_scroll_content_size()
        |> State.ensure_cursor_visible()
        |> dragging({50, 1})

      before = state.scroll.offset_y

      assert {:drag_select, moved, {:select_range, {50, 1}, {line, _}}} =
               Reducer.input_to_buffer_action(state, {:cursor_pos, {60, -30}})

      assert line < 50
      assert moved.scroll.offset_y < before, "the view did not follow the drag up"
      assert_cursor_row_visible(moved)
    end
  end

  # QA B-227: a press on the scrollbar track, off the thumb, was a text click:
  # the caret jumped to the line under the pointer and a drag selected text.
  describe "a press on the scrollbar track" do
    defp long_field do
      Enum.map_join(1..100, "\n", &"line #{&1}")
      |> store_backed_field()
      |> Reducer.update_scroll_content_size()
    end

    test "below the thumb pages down and leaves the caret (store-backed)" do
      state = long_field()
      track_x = state.frame.size.width - 7

      assert State.scrollbar_track_hit_test(state, {track_x, 45}) == {:y, :after}

      assert {:local_update, paged} =
               Reducer.input_to_buffer_action(
                 state,
                 {:cursor_button, {:btn_left, 1, [], {track_x, 45}}}
               )

      assert paged.cursor == {1, 1}
      assert paged.selection == nil and paged.text_drag in [nil, false]
      assert paged.scroll.offset_y == state.scroll.viewport_height
    end

    test "above the thumb pages up, clamped at the top (direct)" do
      state = %{long_field() | input_mode: :direct}
      state = %{state | scroll: %{state.scroll | offset_y: 20}}
      track_x = state.frame.size.width - 7
      {_track_y, track_length, _, _} = State.scrollbar_track_info(state, :y)

      # the thumb has moved off the top; its minimum length is 20 px
      assert State.scrollbar_track_hit_test(state, {track_x, 2}) == {:y, :before}
      assert State.scrollbar_track_hit_test(state, {track_x, track_length + 20}) == nil

      assert {:noop, paged} =
               Reducer.process_input(state, {:cursor_button, {:btn_left, 1, [], {track_x, 2}}})

      assert paged.scroll.offset_y == 0
      assert paged.cursor == state.cursor
    end

    test "on the thumb is still a drag, and inside the text is still a click" do
      state = long_field()
      track_x = state.frame.size.width - 7

      assert State.scrollbar_track_hit_test(state, {track_x, 5}) == nil
      assert State.scrollbar_hit_test(state, {track_x, 5}) == :y
      assert State.scrollbar_track_hit_test(state, {100, 45}) == nil
    end
  end
end
