defmodule ScenicWidgets.TextField.Reducer do
  @moduledoc """
  Pure state transition functions for TextField.

  Phase 2: Input handling (process_input/2)
  Phase 3: External actions (process_action/2)
  Phase 2: Input handling using ScenicEventsDefinitions
  Handles :key events and converts them to text using key2string/1

  Returns:
  - {:noop, state} - State changed, no parent notification needed
  - {:event, event_data, state} - State changed, notify parent
  """

  alias ScenicWidgets.TextField.{Annotations, Decorations}
  alias ScenicWidgets.TextField.State
  alias Widgex.Scroll.ScrollController
  alias Widgex.Scroll.ScrollState
  use ScenicWidgets.ScenicEventsDefinitions
  use Widgex.Scrollable

  # The modifiers that turn a keystroke into a command rather than a
  # character. Shift and the lock keys are text modifiers — the driver has
  # already applied them by the time a codepoint exists — and :alt is
  # deliberately absent because on macOS Option composes characters
  # (Option+e -> é). See input_to_buffer_action/2 for the full account.
  @command_mods [:ctrl, :meta, :super]

  defp command_modified?(mods), do: Enum.any?(mods, &(&1 in @command_mods))

  # Debounce period (ms) to ignore keypresses right after gaining focus.
  # This prevents the key that triggered focus (e.g., "k" from space+k) from being inserted.
  @focus_debounce_ms 50

  # Double-click threshold in milliseconds
  @double_click_ms 400

  # ===== DIRECT INPUT PROCESSING =====

  @doc """
  Process raw Scenic input events (for direct input mode).
  Uses ScenicEventsDefinitions for key matching and conversion.
  """

  # ===== TEXT INPUT - Codepoint events ONLY =====

  # Handle codepoint events (direct character input from driver)
  # Codepoint is a string (single UTF-8 character)
  # NOTE: We ONLY handle codepoint events for text input to avoid duplicate insertions.
  # When a user presses a letter key, Scenic sends BOTH :codepoint and :key events.
  # We use :codepoint for text input and :key only for non-character keys (arrows, backspace, etc.)

  # Debounce: Ignore codepoints that arrive immediately after focus (e.g., "k" from space+k shortcut)
  def process_input(
        %State{focused: true, focus_time: focus_time} = state,
        {:codepoint, _} = _input
      )
      when is_integer(focus_time) do
    now = System.monotonic_time(:millisecond)

    if now - focus_time < @focus_debounce_ms do
      # Input arrived too soon after focus - ignore it (likely the focus-triggering key)
      {:noop, state}
    else
      # Past debounce window - process normally
      process_input_codepoint(state, _input)
    end
  end

  def process_input(%State{focused: true} = state, {:codepoint, {char, _mods}} = input)
      when is_bitstring(char) do
    process_input_codepoint(state, input)
  end

  # A command chord is reported by the driver twice: as the :key the chord
  # is bound to, and again as the codepoint of the letter under the finger.
  # The chord is handled from the :key. Its codepoint is not text, so it is
  # dropped here — otherwise Ctrl+V, having pasted, would also type a "v".
  # This is the direct-mode twin of the same rule in input_to_buffer_action/2.
  defp process_input_codepoint(state, {:codepoint, {char, mods}})
       when is_bitstring(char) and is_list(mods) do
    if command_modified?(mods) do
      {:noop, state}
    else
      insert_codepoint(state, char)
    end
  end

  defp insert_codepoint(state, char) do
    # Push undo before making changes
    state_with_undo = State.push_undo(state)
    # Delete selection first if any, then insert
    state_after_delete = delete_selection(state_with_undo)
    new_state = insert_char(state_after_delete, char)
    {:event, {:text_changed, state.id, State.get_text(new_state)}, new_state}
  end

  # ===== TEXT INPUT - Using key2string conversion =====
  # REMOVED: We no longer handle text input via :key events to avoid duplicate insertions
  # See codepoint handler above - that's the only way text gets inserted now

  # # Handle all valid text input characters (letters, numbers, punctuation, space, enter)
  # def process_input(%State{focused: true} = state, input) when input in @valid_text_input_characters do
  #   char = key2string(input)
  #   # IO.puts("🔍 TEXT INPUT: '#{char}', selection: #{inspect(state.selection)}")
  #   # Delete selection first if any, then insert
  #   state_after_delete = delete_selection(state)
  #   # IO.puts("🔍 After delete_selection: cursor #{inspect(state_after_delete.cursor)}, lines: #{inspect(state_after_delete.lines)}")
  #   new_state = insert_char(state_after_delete, char)
  #   {:event, {:text_changed, state.id, State.get_text(new_state)}, new_state}
  # end

  # ===== SPECIAL KEYS =====

  # Enter key - insert newline in multi_line mode (doesn't send codepoint event, only key event)
  def process_input(
        %State{focused: true, mode: :multi_line} = state,
        {:key, {:key_enter, key_state, _mods}}
      )
      when key_state > 0 do
    # key_state > 0 matches both press (1) and repeat (2) events
    state_with_undo = State.push_undo(state)
    state_after_delete = delete_selection(state_with_undo)
    new_state = insert_char(state_after_delete, "\n")
    {:event, {:text_changed, state.id, State.get_text(new_state)}, new_state}
  end

  # Enter key - emit :enter_pressed event in single_line mode (for command bars, search fields, etc.)
  #
  # PLAIN Enter only. A modified Enter belongs to the host: Shift+Enter in a
  # search bar means "the previous match", and reporting it as an ordinary
  # Enter made the host do both — forward from the event, back from the key —
  # which nets out to the cursor never moving at all.
  def process_input(
        %State{focused: true, mode: :single_line} = state,
        {:key, {:key_enter, key_state, mods}}
      )
      when key_state > 0 and mods == [] do
    # Don't insert newline - emit event for parent to handle
    {:event, {:enter_pressed, state.id, State.get_text(state)}, state}
  end

  # Tab in a single-line field means "the next field", which only the host
  # knows about — a one-line input has nothing to indent.
  def process_input(
        %State{focused: true, mode: :single_line} = state,
        {:key, {:key_tab, key_state, mods}}
      )
      when key_state > 0 do
    {:event, {:tab_pressed, state.id, :shift in mods}, state}
  end

  # Escape key - emit :escape_pressed event for parent to handle (close dialogs, etc.)
  #
  # The key is `:key_esc`. That is what the driver emits (scenic_driver_local
  # maps X11 keysym 0xFF1B to :key_esc) and what
  # ScenicWidgets.ScenicEventsDefinitions declares as @escape_key. There is no
  # :key_escape — a clause matching it can only ever fire from a test harness
  # sending the wrong atom, which makes a passing test prove nothing about
  # what a user's keyboard does.
  def process_input(%State{focused: true} = state, {:key, {:key_esc, key_state, _mods}})
      when key_state > 0 do
    {:event, {:escape_pressed, state.id}, state}
  end

  # Backspace - delete selection or character before cursor
  # key_state > 0 matches both press (1) and repeat (2) for key-hold functionality
  def process_input(
        %State{focused: true, selection: selection} = state,
        {:key, {:key_backspace, key_state, _mods}}
      )
      when selection != nil and key_state > 0 do
    state_with_undo = State.push_undo(state)
    new_state = delete_selection(state_with_undo)
    {:event, {:text_changed, state.id, State.get_text(new_state)}, new_state}
  end

  # Ctrl+Backspace and Ctrl+Delete take a word. This lives in the DIRECT input
  # path as well as the store-backed one — the two are separate, and a field
  # embedded in another component (the search pane's, say) runs through this
  # one. Wired into only half of them, the shortcut works in the document and
  # quietly does nothing in every dialog and pane.
  def process_input(%State{focused: true} = state, {:key, {:key_backspace, key_state, mods}})
      when key_state > 0 do
    state_with_undo = State.push_undo(state)

    new_state =
      if :ctrl in mods,
        do: delete_word_before_cursor(state_with_undo),
        else: delete_before_cursor(state_with_undo)

    {:event, {:text_changed, state.id, State.get_text(new_state)}, new_state}
  end

  # Delete - delete selection or character at cursor
  # key_state > 0 matches both press (1) and repeat (2) for key-hold functionality
  def process_input(
        %State{focused: true, selection: selection} = state,
        {:key, {:key_delete, key_state, _mods}}
      )
      when selection != nil and key_state > 0 do
    state_with_undo = State.push_undo(state)
    new_state = delete_selection(state_with_undo)
    {:event, {:text_changed, state.id, State.get_text(new_state)}, new_state}
  end

  def process_input(%State{focused: true} = state, {:key, {:key_delete, key_state, mods}})
      when key_state > 0 do
    state_with_undo = State.push_undo(state)

    new_state =
      if :ctrl in mods,
        do: delete_word_at_cursor(state_with_undo),
        else: delete_at_cursor(state_with_undo)

    {:event, {:text_changed, state.id, State.get_text(new_state)}, new_state}
  end

  # Arrow keys with Shift - text selection
  # key_state > 0 matches both press (1) and repeat (2) for key-hold functionality
  # With Ctrl they step a word, by the boundaries Ctrl+Backspace / Ctrl+Delete
  # use, which are the document's: Ctrl was ignored and the keys moved one
  # character (QA B-173).
  def process_input(%State{focused: true} = state, {:key, {:key_left, key_state, mods}})
      when key_state > 0 do
    direction = if :ctrl in mods, do: :word_left, else: :left

    if :shift in mods do
      {:noop, move_cursor_with_selection(state, direction)}
    else
      {:noop, move_cursor(state, direction) |> clear_selection()}
    end
  end

  def process_input(%State{focused: true} = state, {:key, {:key_right, key_state, mods}})
      when key_state > 0 do
    direction = if :ctrl in mods, do: :word_right, else: :right

    if :shift in mods do
      {:noop, move_cursor_with_selection(state, direction)}
    else
      {:noop, move_cursor(state, direction) |> clear_selection()}
    end
  end

  def process_input(%State{focused: true} = state, {:key, {:key_up, key_state, mods}})
      when key_state > 0 do
    if :shift in mods do
      {:noop, move_cursor_with_selection(state, :up)}
    else
      {:noop, move_cursor(state, :up) |> clear_selection()}
    end
  end

  def process_input(%State{focused: true} = state, {:key, {:key_down, key_state, mods}})
      when key_state > 0 do
    if :shift in mods do
      new_state = move_cursor_with_selection(state, :down)
      {:noop, new_state}
    else
      {:noop, move_cursor(state, :down) |> clear_selection()}
    end
  end

  # Ctrl+Home / Ctrl+End go to the start / end of the text (with Shift,
  # selecting there), as in the document. They matched no clause, so in a
  # one-line field (find, replace, Save As, rename) they did nothing (QA B-192).
  def process_input(%State{focused: true} = state, {:key, {key, key_state, mods}})
      when key in [:key_home, :key_end] and key_state > 0 and
             mods in [[:ctrl], [:ctrl, :shift], [:shift, :ctrl]] do
    direction = if key == :key_home, do: :text_start, else: :text_end

    if :shift in mods do
      {:noop, move_cursor_with_selection(state, direction)}
    else
      {:noop, move_cursor(state, direction) |> clear_selection()}
    end
  end

  # Home/End keys
  def process_input(%State{focused: true} = state, @home_key) do
    {:noop, state |> move_cursor(:line_start) |> clear_selection()}
  end

  def process_input(%State{focused: true} = state, @end_key) do
    {:noop, state |> move_cursor(:line_end) |> clear_selection()}
  end

  # Shift+Home / Shift+End select to the line's start or end, as in the
  # document: a find query or a file name is most often taken whole that way
  # (QA B-172). They matched no clause, so the keys did nothing at all.
  def process_input(%State{focused: true} = state, {:key, {:key_home, 1, [:shift]}}) do
    {:noop, move_cursor_with_selection(state, :line_start)}
  end

  def process_input(%State{focused: true} = state, {:key, {:key_end, 1, [:shift]}}) do
    {:noop, move_cursor_with_selection(state, :line_end)}
  end

  # Escape - lose focus and notify parent of escape (distinct from click-outside focus_lost)
  # Parents like HyperCard listen for {:escape_pressed, id} to cancel edit mode.
  def process_input(%State{focused: true} = state, @escape_key) do
    {:event, {:escape_pressed, state.id}, %{state | focused: false}}
  end

  # Tab - emit tab_pressed event so parent can handle field switching
  # (Inserting literal tab characters is rarely useful; parents like HyperCard
  #  use this event to cycle focus between title → content → title)
  def process_input(%State{focused: true} = state, @tab_key) do
    {:event, {:tab_pressed, state.id}, state}
  end

  # ===== KEYBOARD SHORTCUTS =====

  # Ctrl+A - Select all
  def process_input(%State{focused: true} = state, @ctrl_a) do
    {:noop, select_all(state)}
  end

  # Ctrl+C - Copy selection to clipboard (works even when unfocused)
  def process_input(%State{selection: selection} = state, @ctrl_c) when selection != nil do
    text = get_selected_text(state)
    # Send clipboard event to parent (Scenic doesn't have system clipboard access)
    {:event, {:clipboard_copy, state.id, text}, state}
  end

  def process_input(%State{} = state, @ctrl_c) do
    # No selection - do nothing
    {:noop, state}
  end

  # Ctrl+X - Cut selection to clipboard (works even when unfocused)
  def process_input(%State{selection: selection} = state, @ctrl_x) when selection != nil do
    text = get_selected_text(state)
    new_state = delete_selection(state)
    # Send clipboard event to parent
    {:event, {:clipboard_cut, state.id, text}, new_state}
  end

  def process_input(%State{} = state, @ctrl_x) do
    # No selection - do nothing
    {:noop, state}
  end

  # Ctrl+V - Paste from clipboard (works even when unfocused for testing)
  def process_input(%State{} = state, @ctrl_v) do
    # Emit event to request clipboard data from parent
    # Parent will call insert_text action with the clipboard content
    {:event, {:clipboard_paste_requested, state.id}, state}
  end

  # Ctrl+S - Save (emit event for parent to handle)
  def process_input(%State{focused: true} = state, @ctrl_s) do
    {:event, {:save_requested, state.id, State.get_text(state)}, state}
  end

  # Ctrl+F - Find (emit event to open search dialog)
  def process_input(%State{focused: true} = state, @ctrl_f) do
    {:event, {:find_requested, state.id}, state}
  end

  # Ctrl+H - Find & Replace (emit event to open replace bar)
  def process_input(%State{focused: true} = state, @ctrl_h) do
    {:event, {:replace_mode_requested, state.id}, state}
  end

  # Ctrl+G - Go to line (emit event; the parent owns the prompt).
  #
  # This key used to mean "next match", which is gedit's binding. It was moved
  # to F3 — the near-universal find-next key — so that Ctrl+G could take the
  # equally universal Go to Line. Note the old handler was guarded on
  # `length(matches) > 0`, so Ctrl+G did nothing at all unless a search was
  # already running; nothing that worked has been taken away.
  def process_input(%State{focused: true} = state, @ctrl_g) do
    {:event, {:goto_line_requested, state.id}, state}
  end

  # F3 - Go to next match (if searching)
  def process_input(
        %State{focused: true, search_matches: matches, search_current_index: idx} = state,
        {:key, {:key_f3, 1, []}}
      )
      when length(matches) > 0 do
    # Cycle to next match
    next_idx = rem(idx + 1, length(matches))
    {line, col, _text} = Enum.at(matches, next_idx)

    new_state =
      %{state | search_current_index: next_idx, cursor: {line, col}}
      |> State.ensure_cursor_visible()

    {:event, {:search_navigated, state.id, next_idx, length(matches)}, new_state}
  end

  # ===== SHIFT KEY TRACKING (for Shift+scroll horizontal scrolling) =====
  # NOTE: These MUST come BEFORE the key release catch-all so shift release is tracked

  # Track Shift key press - both left and right shift
  def process_input(%State{scroll: scroll} = state, {:key, {:key_leftshift, 1, _}}) do
    {:noop, %{state | scroll: set_scroll_shift(scroll, true)}}
  end

  def process_input(%State{scroll: scroll} = state, {:key, {:key_rightshift, 1, _}}) do
    {:noop, %{state | scroll: set_scroll_shift(scroll, true)}}
  end

  # Track Shift key release
  def process_input(%State{scroll: scroll} = state, {:key, {:key_leftshift, 0, _}}) do
    {:noop, %{state | scroll: set_scroll_shift(scroll, false)}}
  end

  def process_input(%State{scroll: scroll} = state, {:key, {:key_rightshift, 0, _}}) do
    {:noop, %{state | scroll: set_scroll_shift(scroll, false)}}
  end

  # ===== KEY RELEASE EVENTS - Ignore all others =====

  # Ignore other key release events (state: 0)
  def process_input(state, {:key, {_key, @key_released, _mods}}) do
    {:noop, state}
  end

  # ===== UNFOCUSED - Ignore all other keyboard input =====

  def process_input(%State{focused: false} = state, {:key, _}) do
    {:noop, state}
  end

  # ===== SCROLL INPUT =====

  # Handle scroll input with smart Shift+scroll support
  def process_input(%State{} = state, {:cursor_scroll, {{dx, dy}, {_x, _y}}}) do
    handle_scroll_input_smart(state, dx, dy)
  end

  def process_input(%State{} = state, {:cursor_scroll, {dx, dy, _x, _y}}) do
    handle_scroll_input_smart(state, dx, dy)
  end

  # ===== SCROLLBAR DRAG =====

  # Mouse button release - end scrollbar drag
  def process_input(
        %State{scrollbar_drag: drag} = state,
        {:cursor_button, {:btn_left, 0, _, _pos}}
      )
      when drag != nil do
    {:noop, %{state | scrollbar_drag: nil, scrollbar_drag_start: nil, scrollbar_drag_offset: nil}}
  end

  # Mouse move during scrollbar drag
  def process_input(
        %State{
          scrollbar_drag: :x,
          scrollbar_drag_start: {start_x, _},
          scrollbar_drag_offset: start_offset,
          scroll: scroll
        } = state,
        {:cursor_pos, {x, _y}}
      ) do
    # Calculate how far we've dragged in pixels
    drag_delta = x - start_x

    # Convert to scroll offset based on track/content ratio
    {_track_start, track_length, content_size, viewport_size} =
      State.scrollbar_track_info(state, :x)

    new_offset_x =
      drag_offset(start_offset, drag_delta, track_length, content_size, viewport_size)

    new_scroll = %{scroll | offset_x: new_offset_x}

    {:noop, %{state | scroll: new_scroll}}
  end

  def process_input(
        %State{
          scrollbar_drag: :y,
          scrollbar_drag_start: {_, start_y},
          scrollbar_drag_offset: start_offset,
          scroll: scroll
        } = state,
        {:cursor_pos, {_x, y}}
      ) do
    drag_delta = y - start_y

    {_track_start, track_length, content_size, viewport_size} =
      State.scrollbar_track_info(state, :y)

    new_offset_y =
      drag_offset(start_offset, drag_delta, track_length, content_size, viewport_size)

    new_scroll = %{scroll | offset_y: new_offset_y}

    {:noop, %{state | scroll: new_scroll}}
  end

  # ===== TEXT DRAG (direct mode) =====

  # A press in the field starts a drag; moving the pointer selects from the
  # press to it, as in the document (QA B-118: one-line fields had no drag).
  def process_input(%State{text_drag: true} = state, {:cursor_button, {:btn_left, 0, _, _pos}}) do
    {:noop, %{state | text_drag: nil, text_drag_start: nil}}
  end

  def process_input(
        %State{text_drag: true, text_drag_start: start_pos} = state,
        {:cursor_pos, coords}
      )
      when start_pos != nil do
    case State.click_to_cursor(state, coords) do
      ^start_pos -> {:noop, %{state | cursor: start_pos, selection: nil}}
      pos -> {:noop, %{state | cursor: pos, selection: {start_pos, pos}}}
    end
  end

  # ===== CLICK TO FOCUS =====

  # Click on scrollbar - start drag (check before focus handling)
  def process_input(%State{} = state, {:cursor_button, {:btn_left, 1, _, pos}}) do
    case State.scrollbar_hit_test(state, pos) || State.scrollbar_track_hit_test(state, pos) do
      :x ->
        # Start horizontal scrollbar drag
        {:noop,
         %{
           state
           | scrollbar_drag: :x,
             scrollbar_drag_start: pos,
             scrollbar_drag_offset: state.scroll.offset_x
         }}

      :y ->
        # Start vertical scrollbar drag
        {:noop,
         %{
           state
           | scrollbar_drag: :y,
             scrollbar_drag_start: pos,
             scrollbar_drag_offset: state.scroll.offset_y
         }}

      {axis, side} ->
        # The track, off the thumb: page towards the click (QA B-227)
        {:noop, page_towards(state, axis, side)}

      nil ->
        # Not on scrollbar - handle focus
        handle_click_focus(state, pos)
    end
  end

  defp handle_click_focus(%State{focused: false} = state, pos) do
    inside = State.point_inside?(state, pos)
    # Only allow focus if editable - read-only TextFields should not gain focus
    if inside and state.editable do
      # Click to focus AND position cursor at click location
      {line, col} = State.click_to_cursor(state, pos)

      now = System.monotonic_time(:millisecond)

      new_state = %{
        state
        | focused: true,
          focus_time: now,
          cursor: {line, col},
          selection: nil,
          last_click_time: now,
          last_click_pos: {line, col},
          last_click_count: 1,
          text_drag: true,
          text_drag_start: {line, col}
      }

      {:event, {:focus_gained, state.id}, new_state}
    else
      {:noop, state}
    end
  end

  defp handle_click_focus(%State{focused: true} = state, pos) do
    if State.point_inside?(state, pos) do
      # Click inside while focused - move cursor to click position
      new_state = click_select(state, State.click_to_cursor(state, pos))
      {:event, {:text_changed, state.id, State.get_text(new_state)}, new_state}
    else
      {:event, {:focus_lost, state.id}, %{state | focused: false}}
    end
  end

  # Clicks in a row on one spot: 2 select the word, 3 the line, as in the
  # document. One-line fields (find bar, Save As name) only ever placed the
  # caret, so a double-clicked word could not be typed over (QA B-118).
  defp click_select(state, {line, _col} = click_pos) do
    now = System.monotonic_time(:millisecond)

    count =
      case {state.last_click_time, state.last_click_pos} do
        {last_time, ^click_pos}
        when is_integer(last_time) and now - last_time < @double_click_ms ->
          state.last_click_count + 1

        _ ->
          1
      end

    clicked = %{state | last_click_time: now, last_click_pos: click_pos, last_click_count: count}

    case {count, State.word_boundaries_at(state, click_pos)} do
      {2, {start_col, end_col}} ->
        %{
          clicked
          | selection: {{line, start_col}, {line, end_col}},
            cursor: {line, end_col},
            text_drag: nil,
            text_drag_start: nil
        }

      {count, _} when count >= 3 ->
        line_end = {line, String.length(State.get_line(state, line)) + 1}

        %{
          clicked
          | selection: {{line, 1}, line_end},
            cursor: line_end,
            text_drag: nil,
            text_drag_start: nil
        }

      _ ->
        %{
          clicked
          | cursor: click_pos,
            selection: nil,
            text_drag: true,
            text_drag_start: click_pos
        }
    end
  end

  # The first line at or after `line` that is drawn, skipping the lines a
  # fold hides.
  defp next_drawn_line(%State{folds: folds} = state, line) do
    if folds != nil and MapSet.size(folds) > 0 and line <= State.line_count(state) and
         ScenicWidgets.TextField.Folding.hiding_header(state.lines, folds, line) != nil,
       do: next_drawn_line(state, line + 1),
       else: line
  end

  # ===== FALLBACK - Unhandled input =====

  def process_input(state, {:key, {:key_v, 1, [:ctrl]}} = _input) do
    # Fallback for Ctrl+V if not caught above
    {:noop, state}
  end

  # Catch-all for unhandled input
  def process_input(state, _input) do
    {:noop, state}
  end

  # ===== EXTERNAL ACTION PROCESSING (Phase 3) =====

  @doc """
  Process high-level actions (for external control mode).
  Phase 3 implementation.
  """
  def process_action(state, {:insert_text, text}) do
    # Push undo before making changes
    state_with_undo = State.push_undo(state)
    # Delete selection if any, then insert text
    state_after_delete = delete_selection(state_with_undo)
    new_state = insert_text_at_cursor(state_after_delete, text)
    {:event, {:text_changed, state.id, State.get_text(new_state)}, new_state}
  end

  # Undo action (from menu)
  def process_action(state, :undo) do
    case State.undo(state) do
      {:ok, new_state} ->
        {:event, {:text_changed, state.id, State.get_text(new_state)}, new_state}

      {:noop, state} ->
        {:noop, state}
    end
  end

  # Redo action (from menu)
  def process_action(state, :redo) do
    case State.redo(state) do
      {:ok, new_state} ->
        {:event, {:text_changed, state.id, State.get_text(new_state)}, new_state}

      {:noop, state} ->
        {:noop, state}
    end
  end

  # Select everything, so the next character typed replaces it.
  def process_action(state, :select_all), do: {:noop, select_all(state)}

  def process_action(%State{folding: false} = state, {fold, _line_or_level})
      when fold in [:toggle_fold, :fold_to_level],
      do: {:noop, state}

  def process_action(%State{folding: false} = state, :unfold_all), do: {:noop, state}

  def process_action(%State{} = state, {:toggle_fold, line}) when is_integer(line) do
    folds = ScenicWidgets.TextField.Folding.toggle(state.lines, state.folds, line)

    if folds == state.folds,
      do: {:noop, state},
      else: {:event, {:folds_changed, state.id, MapSet.to_list(folds)}, %{state | folds: folds}}
  end

  def process_action(%State{} = state, :unfold_all) do
    folds = ScenicWidgets.TextField.Folding.unfold_all()
    {:event, {:folds_changed, state.id, []}, %{state | folds: folds}}
  end

  def process_action(%State{} = state, {:fold_to_level, level}) when level in 1..5 do
    folds = ScenicWidgets.TextField.Folding.fold_to_level(state.lines, level)

    {:event, {:folds_changed, state.id, MapSet.to_list(folds)},
     %{state | folds: folds, fold_level: level}}
  end

  # Perform search across all lines.
  #
  # `opts` carries `case_sensitive:` and `regex:`, both defaulting to off —
  # the plain find everyone expects. A regex that does not compile finds
  # nothing rather than raising: a half-typed pattern is a normal thing to
  # have in a search box, not an error worth taking the editor down for.
  def process_action(%State{} = state, {:search, query}) when is_binary(query) and query != "",
    do: process_action(state, {:search, query, []})

  def process_action(%State{lines: lines} = state, {:search, query, opts})
      when is_binary(query) and query != "" do
    matches = find_all_matches(lines, query, opts)
    match_count = length(matches)

    new_state = %{state | search_query: query, search_matches: matches, search_current_index: 0}

    # Jump to first match if any
    new_state =
      if match_count > 0 do
        {line, col, _text} = hd(matches)

        %{
          new_state
          | cursor: {line, col},
            folds: ScenicWidgets.TextField.Folding.expand_to_line(state.lines, state.folds, line)
        }
        |> State.ensure_cursor_visible()
      else
        new_state
      end

    {:event, {:search_complete, state.id, query, match_count}, new_state}
  end

  # Clear search state
  def process_action(state, :clear_search) do
    new_state = %{state | search_query: nil, search_matches: [], search_current_index: 0}
    {:event, {:search_cleared, state.id}, new_state}
  end

  # Navigate to next search match
  def process_action(
        %State{search_matches: matches, search_current_index: idx} = state,
        :find_next
      )
      when length(matches) > 0 do
    next_idx = rem(idx + 1, length(matches))
    {line, col, _text} = Enum.at(matches, next_idx)

    new_state =
      %{
        state
        | search_current_index: next_idx,
          cursor: {line, col},
          folds: ScenicWidgets.TextField.Folding.expand_to_line(state.lines, state.folds, line)
      }
      |> State.ensure_cursor_visible()

    {:event, {:search_navigated, state.id, next_idx, length(matches)}, new_state}
  end

  def process_action(state, :find_next) do
    # No matches to navigate
    {:noop, state}
  end

  # Navigate to previous search match
  def process_action(
        %State{search_matches: matches, search_current_index: idx} = state,
        :find_prev
      )
      when length(matches) > 0 do
    prev_idx = if idx == 0, do: length(matches) - 1, else: idx - 1
    {line, col, _text} = Enum.at(matches, prev_idx)

    new_state =
      %{
        state
        | search_current_index: prev_idx,
          cursor: {line, col},
          folds: ScenicWidgets.TextField.Folding.expand_to_line(state.lines, state.folds, line)
      }
      |> State.ensure_cursor_visible()

    {:event, {:search_navigated, state.id, prev_idx, length(matches)}, new_state}
  end

  def process_action(state, :find_prev) do
    # No matches to navigate
    {:noop, state}
  end

  def process_action(state, _action) do
    {:noop, state}
  end

  # ===========================================================================
  # BUFFER-BACKED MODE: Input to Buffer Action Conversion
  # ===========================================================================

  @doc """
  Convert raw Scenic input events to buffer actions for store_backed mode.

  Returns:
  - nil - No action (unhandled input)
  - {:clipboard_copy, text} - Copy selected text (handled locally)
  - {:clipboard_cut, text} - Cut selected text (handled locally + buffer action)
  - {:clipboard_paste} - Paste from clipboard (fetches clipboard then sends to buffer)
  - {:local_update, new_state} - Local-only update (focus, scrollbar drag)
  - action - Buffer action tuple/atom to send to Buffer.Process
  """
  # Command-modified key presses are also reported by GLFW as codepoints. They
  # belong to the shortcut owner and must never become document text.
  #
  # Only COMMAND modifiers disqualify a codepoint. This used to reject any
  # non-empty mods list, which silently swallowed every shifted character —
  # capitals, and `!@#$%^&*()_+{}|:"<>?` with them — because the driver reports
  # Shift+a as {"A", [:shift]}. Shift and the lock keys are text modifiers: the
  # driver has ALREADY applied them to produce the character, so by the time a
  # codepoint exists the shift has done its job and carries no further meaning.
  #
  # :alt is deliberately absent. On macOS Option is a text modifier
  # (Option+e -> é, Option+3 -> #), and dropping those would break typing on the
  # platform we are about to support. Known gap: AltGr on X11/Windows is
  # reported as ctrl+alt, so AltGr characters are still swallowed by the :ctrl
  # clause below.
  def input_to_buffer_action(%State{focused: true}, {:codepoint, {char, mods}})
      when is_bitstring(char) and is_list(mods) do
    if command_modified?(mods) do
      nil
    else
      {:insert, char, :at_cursor}
    end
  end

  # Enter key - insert newline
  def input_to_buffer_action(
        %State{focused: true, mode: :multi_line} = state,
        {:key, {:key_enter, key_state, _mods}}
      )
      when key_state > 0 do
    # Two different actions rather than one action plus a flag: whether Enter
    # carries the indentation down is a decision the FRONTEND makes, and the
    # backend should only ever be told what to do.
    if state.auto_indent == false do
      {:newline, :no_indent}
    else
      {:newline, :at_cursor}
    end
  end

  # Shift+Tab - remove one indentation unit from the current line.
  def input_to_buffer_action(
        %State{focused: true, tab_width: tab_width},
        {:key, {:key_tab, key_state, mods}}
      )
      when key_state > 0 and mods == [:shift] do
    {:unindent, tab_width}
  end

  # Tab key - insert tab character. Not with a command modifier held:
  # Ctrl+Tab and Ctrl+Shift+Tab switch tabs in every tabbed editor, and
  # typing a tab for them dirtied a clean file.
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_tab, key_state, mods}})
      when key_state > 0 do
    if command_modified?(mods), do: nil, else: {:insert, "\t", :at_cursor}
  end

  # Backspace, and Ctrl+Backspace for a whole word.
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_backspace, key_state, mods}})
      when key_state > 0 do
    if :ctrl in mods, do: {:delete, :prev_word}, else: {:delete, :before_cursor}
  end

  # Delete, and Ctrl+Delete for a whole word.
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_delete, key_state, mods}})
      when key_state > 0 do
    if :ctrl in mods, do: {:delete, :next_word}, else: {:delete, :at_cursor}
  end

  # Arrow keys - cursor movement
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_left, key_state, mods}})
      when key_state > 0 do
    cond do
      :ctrl in mods and :shift in mods -> {:select_text, :prev_word}
      :ctrl in mods -> {:move_cursor, :prev_word}
      :shift in mods -> {:select_text, :left, 1}
      true -> {:move_cursor, :left, 1}
    end
  end

  def input_to_buffer_action(%State{focused: true}, {:key, {:key_right, key_state, mods}})
      when key_state > 0 do
    cond do
      # Ctrl+Shift together: a word, WITH the text. Checked before plain ctrl,
      # which otherwise swallows it and moves the cursor selecting nothing.
      :ctrl in mods and :shift in mods -> {:select_text, :next_word}
      :ctrl in mods -> {:move_cursor, :next_word}
      :shift in mods -> {:select_text, :right, 1}
      true -> {:move_cursor, :right, 1}
    end
  end

  # Up/Down are the one movement whose meaning depends on the VIEW: under word
  # wrap "the line above" is the visual row above, which the store cannot know
  # — wrapping is a function of this widget's frame and font. So when display
  # and source disagree, the widget resolves the move itself and hands the
  # store an absolute position instead of a direction.
  #
  # `{:display_move, goal, action}` is not a store action: `handle_store_backed_input/2`
  # unwraps it, keeps the goal column locally, and dispatches `action`.
  def input_to_buffer_action(%State{focused: true} = state, {:key, {:key_up, key_state, mods}})
      when key_state > 0 do
    vertical_buffer_action(state, -1, :up, :shift in mods)
  end

  def input_to_buffer_action(%State{focused: true} = state, {:key, {:key_down, key_state, mods}})
      when key_state > 0 do
    vertical_buffer_action(state, 1, :down, :shift in mods)
  end

  # Page Up/Down are Up/Down by a screenful, and a screenful is a count of
  # ROWS: under word wrap a long line is several, a folded block is one. The
  # host used to page by source lines, which under a fold landed the caret
  # inside a folded body and under wrap skipped text never shown (QA B-204).
  def input_to_buffer_action(
        %State{focused: true} = state,
        {:key, {:key_pageup, key_state, mods}}
      )
      when key_state > 0 do
    vertical_buffer_action(state, -page_rows(state), :up, :shift in mods)
  end

  def input_to_buffer_action(
        %State{focused: true} = state,
        {:key, {:key_pagedown, key_state, mods}}
      )
      when key_state > 0 do
    vertical_buffer_action(state, page_rows(state), :down, :shift in mods)
  end

  # Home/End keys. With Shift they extend the selection, like every other
  # movement key.
  #
  # The target is sent as :line_start / :line_end rather than as coordinates
  # this component works out for itself. It is tempting to resolve it here —
  # the text is right there — but this component's copy of the document is a
  # MIRROR, and immediately after the host switches buffers it is a mirror of
  # the previous one. Resolving "the end of this line" against a stale mirror
  # produced a selection that reached into a line the person could not see,
  # and a copy that quietly took two lines instead of one. Where the end of a
  # line is, is a fact about the document, so the document answers it.
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_home, key_state, mods}})
      when key_state > 0 do
    if :shift in mods do
      {:select_to, :line_start}
    else
      {:move_cursor, :line_start}
    end
  end

  def input_to_buffer_action(%State{focused: true}, {:key, {:key_end, key_state, mods}})
      when key_state > 0 do
    if :shift in mods do
      {:select_to, :line_end}
    else
      {:move_cursor, :line_end}
    end
  end

  # Ctrl+A - Select all
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_a, 1, [:ctrl]}}) do
    :select_all
  end

  # Ctrl+C - Copy. In store_backed mode the store is the source of truth for
  # the selection shape; TextField's local `selection` mirror can lag behind a
  # mouse-drag by one publish. Route the action through unconditionally — the
  # store's reducer no-ops {:copy, :selection} when it has no selection.
  # (Regression origin: a host editor's mouse-drag + Ctrl+X data-loss bug.)
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_c, 1, [:ctrl]}}) do
    {:copy, :selection}
  end

  # Ctrl+X - Cut. Same rationale as Ctrl+C above — pass through to the buffer
  # and let the buffer decide whether there is anything to cut.
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_x, 1, [:ctrl]}}) do
    {:cut, :selection}
  end

  # Ctrl+V - Paste. key_state > 0: a held Ctrl+V keeps pasting (QA B-224).
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_v, key_state, [:ctrl]}})
      when key_state > 0 do
    {:clipboard_paste}
  end

  # Canonical undo/redo bindings. key_state > 0: a held Ctrl+Z keeps
  # undoing, as in Sublime, and a held redo keeps redoing (QA B-224).
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_z, key_state, [:ctrl]}})
      when key_state > 0 do
    :undo
  end

  def input_to_buffer_action(%State{focused: true}, {:key, {:key_z, key_state, mods}})
      when key_state > 0 and mods in [[:ctrl, :shift], [:shift, :ctrl]] do
    :redo
  end

  # Ctrl+Y is Redo as well, as in Sublime on Linux and Windows.
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_y, key_state, [:ctrl]}})
      when key_state > 0 do
    :redo
  end

  # Ctrl+S - Save (pass through to parent)
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_s, 1, [:ctrl]}}) do
    :save
  end

  # Ctrl+F - Find (emit event to parent)
  def input_to_buffer_action(%State{focused: true} = state, {:key, {:key_f, 1, [:ctrl]}}) do
    {:find_requested, state.id}
  end

  # Ctrl+H - Find & Replace (emit event to parent)
  def input_to_buffer_action(%State{focused: true} = state, {:key, {:key_h, 1, [:ctrl]}}) do
    {:replace_mode_requested, state.id}
  end

  # Ctrl+G - Go to Line (emit event to parent; the parent owns the prompt).
  #
  # This must live here, not only in process_input/2: store_backed consumers
  # never reach process_input/2 at all — handle_store_backed_input/2 routes
  # every event through input_to_buffer_action/2 instead. A shortcut added only
  # to the other path is dead code for them.
  def input_to_buffer_action(%State{focused: true} = state, {:key, {:key_g, 1, [:ctrl]}}) do
    {:goto_line_requested, state.id}
  end

  # F3 - next search match, for store_backed consumers.
  # key_state > 0: a held F3 keeps finding (QA B-223).
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_f3, key_state, []}})
      when key_state > 0 do
    :find_next
  end

  # Shift+F3 - previous search match, as the find bar's own Shift+F3 does
  # while it holds the keyboard (QA B-132).
  def input_to_buffer_action(%State{focused: true}, {:key, {:key_f3, key_state, [:shift]}})
      when key_state > 0 do
    :find_prev
  end

  # ===== SCROLLBAR DRAG (store_backed mode) =====

  # Mouse button release - end scrollbar drag
  def input_to_buffer_action(
        %State{scrollbar_drag: drag} = state,
        {:cursor_button, {:btn_left, 0, _, _pos}}
      )
      when drag != nil do
    {:local_update,
     %{state | scrollbar_drag: nil, scrollbar_drag_start: nil, scrollbar_drag_offset: nil}}
  end

  # Mouse move during horizontal scrollbar drag
  def input_to_buffer_action(
        %State{
          scrollbar_drag: :x,
          scrollbar_drag_start: {start_x, _},
          scrollbar_drag_offset: start_offset,
          scroll: scroll
        } = state,
        {:cursor_pos, {x, _y}}
      ) do
    drag_delta = x - start_x

    {_track_start, track_length, content_size, viewport_size} =
      State.scrollbar_track_info(state, :x)

    new_offset_x =
      drag_offset(start_offset, drag_delta, track_length, content_size, viewport_size)

    new_scroll = %{scroll | offset_x: new_offset_x}

    {:local_update, %{state | scroll: new_scroll}}
  end

  # Mouse move during vertical scrollbar drag
  def input_to_buffer_action(
        %State{
          scrollbar_drag: :y,
          scrollbar_drag_start: {_, start_y},
          scrollbar_drag_offset: start_offset,
          scroll: scroll
        } = state,
        {:cursor_pos, {_x, y}}
      ) do
    drag_delta = y - start_y

    {_track_start, track_length, content_size, viewport_size} =
      State.scrollbar_track_info(state, :y)

    new_offset_y =
      drag_offset(start_offset, drag_delta, track_length, content_size, viewport_size)

    new_scroll = %{scroll | offset_y: new_offset_y}

    {:local_update, %{state | scroll: new_scroll}}
  end

  # Mouse click - check for scrollbar hit first, then focus
  def input_to_buffer_action(%State{} = state, {:cursor_button, {:btn_left, 1, mods, coords}}) do
    hit_result =
      State.scrollbar_hit_test(state, coords) || State.scrollbar_track_hit_test(state, coords)

    case hit_result do
      :x ->
        # Start horizontal scrollbar drag
        {:local_update,
         %{
           state
           | scrollbar_drag: :x,
             scrollbar_drag_start: coords,
             scrollbar_drag_offset: state.scroll.offset_x
         }}

      :y ->
        # Start vertical scrollbar drag
        {:local_update,
         %{
           state
           | scrollbar_drag: :y,
             scrollbar_drag_start: coords,
             scrollbar_drag_offset: state.scroll.offset_y
         }}

      {axis, side} ->
        # The track, off the thumb: page towards the click; the caret stays (QA B-227)
        {:local_update, page_towards(state, axis, side)}

      nil ->
        # Not on scrollbar - handle focus, cursor positioning, double-click, and text drag.
        # In :store_backed mode the TextField receives every click in the
        # viewport (request_input is non-positional), so a click that visually
        # targets a sibling overlay (e.g. an IconMenu dropdown rendered above
        # the buffer pane) still arrives here with point_inside? = true. Drop
        # such clicks before they translate to a buffer cursor mutation.
        # (Regression origin: a host editor bug where a dropdown click corrupted the cursor.)
        if State.point_inside?(state, coords) and
             not store_backed_overlay_click?(state, coords) do
          # Convert click position to cursor line/col
          {line, col} = State.click_to_cursor(state, coords)
          click_pos = {line, col}
          now = System.monotonic_time(:millisecond)

          # Clicks in a row on this spot: 2 selects the word, 3 the line
          click_count =
            case {state.last_click_time, state.last_click_pos} do
              {last_time, last_pos} when is_integer(last_time) and last_pos == click_pos ->
                if now - last_time < @double_click_ms, do: state.last_click_count + 1, else: 1

              _ ->
                1
            end

          cond do
            # Shift+click: select from the caret (or the selection's anchor)
            # to the click, through the contract's {:select_to, pos}. No
            # drag starts, so the selection keeps its anchor (QA B-069).
            :shift in mods ->
              new_state = %{
                state
                | focused: true,
                  text_drag: nil,
                  text_drag_start: nil,
                  last_click_time: nil,
                  last_click_pos: nil,
                  last_click_count: nil
              }

              {:click_move_cursor, new_state, {:select_to, click_pos}}

            click_count >= 3 ->
              # Triple-click: select the whole line with its line break, the
              # caret at the start of the next line, as Sublime does (QA
              # B-070). The last line has no break: select to its end. A
              # folded line's hidden block is part of its drawn row (QA B-356).
              next = next_drawn_line(state, line + 1)
              last = State.line_count(state)

              line_end =
                if next <= last,
                  do: {next, 1},
                  else: {last, String.length(State.get_line(state, last)) + 1}

              new_state = %{
                state
                | focused: true,
                  text_drag: nil,
                  text_drag_start: nil,
                  last_click_time: nil,
                  last_click_pos: nil,
                  last_click_count: nil
              }

              {:double_click_select, new_state, {:select_range, {line, 1}, line_end}}

            click_count == 2 ->
              # Double-click: select word at click position. The click is
              # remembered so that a third one selects the line.
              case State.word_boundaries_at(state, click_pos) do
                {start_col, end_col} ->
                  new_state = %{
                    state
                    | focused: true,
                      text_drag: nil,
                      text_drag_start: nil,
                      last_click_time: now,
                      last_click_pos: click_pos,
                      last_click_count: 2
                  }

                  # The range is given END first. A store's cursor sits at the
                  # second position of a range — that is how a drag works, the
                  # cursor following the pointer — so a word given start-to-end
                  # left the cursor after the word, jumping it away from where
                  # the user had just clicked. Given end-to-start the whole word
                  # is still selected (stores normalise a reversed range, as
                  # they must for a right-to-left drag) and the cursor sits at
                  # the word's start, the nearer of its two ends to the click.
                  {:double_click_select, new_state,
                   {:select_range, {line, end_col}, {line, start_col}}}

                nil ->
                  # No word at position - just move cursor (treat as single click)
                  new_state = %{
                    state
                    | focused: true,
                      text_drag: true,
                      text_drag_start: click_pos,
                      last_click_time: now,
                      last_click_pos: click_pos,
                      last_click_count: 2
                  }

                  {:click_move_cursor, new_state, {:set_cursor, click_pos}}
              end

            true ->
              # Single click: focus, start text drag for potential selection, and move cursor
              new_state = %{
                state
                | focused: true,
                  text_drag: true,
                  text_drag_start: click_pos,
                  last_click_time: now,
                  last_click_pos: click_pos,
                  last_click_count: 1
              }

              # Use :set_cursor for absolute positioning (not :move_cursor which is for relative movement)
              {:click_move_cursor, new_state, {:set_cursor, click_pos}}
          end
        else
          nil
        end
    end
  end

  # Mouse button release - end text drag
  def input_to_buffer_action(
        %State{text_drag: true} = state,
        {:cursor_button, {:btn_left, 0, _, _pos}}
      ) do
    {:local_update, %{state | text_drag: nil, text_drag_start: nil}}
  end

  # Mouse move during text drag - update selection
  def input_to_buffer_action(
        %State{text_drag: true, text_drag_start: start_pos} = state,
        {:cursor_pos, coords}
      )
      when start_pos != nil do
    # Convert current position to line/col
    {line, col} = State.click_to_cursor(state, coords)
    current_pos = {line, col}

    # Only update if position changed
    if current_pos != state.cursor do
      # Follow the selection's end: a pointer held past the view's edge maps
      # to lines outside it, and the store's echo carries this same cursor,
      # so it scrolls nothing (QA B-081).
      moved = State.ensure_cursor_visible(%{state | cursor: current_pos})
      {:drag_select, moved, {:select_range, start_pos, current_pos}}
    else
      nil
    end
  end

  # Scroll handling - local update
  # Format: {{dx, dy}, {x, y}} - delta tuple and position tuple
  def input_to_buffer_action(%State{} = state, {:cursor_scroll, {{dx, dy}, {_x, _y}}}) do
    case handle_scroll_input_smart(state, dx, dy) do
      {:noop, new_state} -> {:local_update, new_state}
      _ -> nil
    end
  end

  # Format: {dx, dy, x, y} - 4-element tuple
  def input_to_buffer_action(%State{} = state, {:cursor_scroll, {dx, dy, _x, _y}}) do
    case handle_scroll_input_smart(state, dx, dy) do
      {:noop, new_state} -> {:local_update, new_state}
      _ -> nil
    end
  end

  # Shift key tracking for shift+scroll horizontal scrolling (store_backed mode)
  def input_to_buffer_action(%State{scroll: scroll} = state, {:key, {:key_leftshift, 1, _}}) do
    {:local_update, %{state | scroll: set_scroll_shift(scroll, true)}}
  end

  def input_to_buffer_action(%State{scroll: scroll} = state, {:key, {:key_rightshift, 1, _}}) do
    {:local_update, %{state | scroll: set_scroll_shift(scroll, true)}}
  end

  def input_to_buffer_action(%State{scroll: scroll} = state, {:key, {:key_leftshift, 0, _}}) do
    {:local_update, %{state | scroll: set_scroll_shift(scroll, false)}}
  end

  def input_to_buffer_action(%State{scroll: scroll} = state, {:key, {:key_rightshift, 0, _}}) do
    {:local_update, %{state | scroll: set_scroll_shift(scroll, false)}}
  end

  # Fallback - unhandled input
  def input_to_buffer_action(_state, _input) do
    nil
  end

  @doc """
  May a read-only field act on this result of `input_to_buffer_action/2`? A
  list of what may, not of what may not: a new editing action is refused until
  someone decides it is harmless.
  """
  def read_only_allows?(nil), do: true

  def read_only_allows?(action) when is_atom(action),
    do: action in [:select_all, :clear_selection, :find_next, :find_prev, :clear_search]

  def read_only_allows?(action) when is_tuple(action) do
    elem(action, 0) in [
      :local_update,
      :click_move_cursor,
      :drag_select,
      :double_click_select,
      :display_move,
      :move_cursor,
      :set_cursor,
      :select_text,
      :select_to,
      :select_range,
      :copy,
      :clipboard_copy,
      :search,
      :find_requested,
      :goto_line_requested
    ]
  end

  @doc """
  The same for a field that holds its own text: may it take on this result of
  `process_input/2`? Here "would it change the text" has an exact answer. A
  paste changes it only later, and saving or replacing is the host's to do, so
  those are named.
  """
  def read_only_allows?(_state, {:event, event, _new_state})
      when elem(event, 0) in [
             :clipboard_paste_requested,
             :save_requested,
             :replace_mode_requested
           ],
      do: false

  def read_only_allows?(%State{lines: lines}, {:event, _event, new_state}),
    do: new_state.lines == lines

  def read_only_allows?(%State{lines: lines}, {:noop, new_state}), do: new_state.lines == lines

  defp vertical_buffer_action(state, step, direction, shift?) do
    if display_equals_source?(state) do
      if shift?,
        do: {:select_text, direction, abs(step)},
        else: {:move_cursor, direction, abs(step)}
    else
      alias ScenicWidgets.TextField.Renderer

      {row, goal} =
        active_display(state) || Renderer.source_to_display_cursor(state, state.cursor)

      target_row = display_step_target(state, row, step)
      in_document? = target_row >= 1 and target_row <= Renderer.display_row_count(state)

      {cursor, landed_row} =
        if in_document?,
          do: {display_target(state, target_row, goal), target_row},
          else: {state.cursor, row}

      # A host that has not implemented {:select_to, _} still gets correct
      # unshifted movement; see the store-backed contract in TextField's docs.
      tag = if shift?, do: :select_to, else: :set_cursor
      {:display_move, {cursor, {landed_row, goal}}, {tag, cursor}}
    end
  end

  @doc """
  The first line of the collapsed run whose row is at `coords`, gutter included;
  nil anywhere else, and where a scrollbar or an overlay is on top.
  """
  def collapsed_line_at(%State{} = state, {_x, y} = coords) do
    if map_size(Decorations.collapsed(state.decorations)) > 0 and
         State.point_inside?(state, coords) and
         not store_backed_overlay_click?(state, coords) and
         State.scrollbar_hit_test(state, coords) == nil and
         State.scrollbar_track_hit_test(state, coords) == nil do
      # As State.click_to_cursor/2 counts rows.
      row = div(max(trunc(y + state.scroll.offset_y - 4), 0), State.line_height(state)) + 1
      ScenicWidgets.TextField.Renderer.collapsed_line(state, row)
    end
  end

  # In :store_backed mode, treat clicks whose local coordinates land far past
  # the rendered text content of the clicked line as belonging to a sibling
  # overlay (e.g. IconMenu dropdown). See click handler comment above.
  # Tolerance of 4× font size past the line text width permits the usual
  # "click past end of line → place cursor at EOL" affordance.
  # Should this click be ignored because it was meant for an overlay?
  #
  # TextField requests :cursor_button non-positionally, so it also receives
  # clicks aimed at things rendered ABOVE it (an IconMenu dropdown, a
  # dialog). Acting on those moves the cursor in the document underneath.
  #
  # The host TELLS us when an overlay owns the pointer (`overlay_open`).
  # This replaces a geometric heuristic that dropped any click landing right
  # of the clicked line's text — which also killed every click on a short or
  # BLANK line (the empty lines between paragraphs), leaving that whitespace
  # dead to the mouse. Clicking past the end of a line now places the cursor
  # at end-of-line, as it should.
  # Rect form: ignore clicks inside the overlay's area only. NOTE for anyone
  # wiring this up — the rect must be in THIS component's local coordinate
  # space. Passing an overlay's own local bounds silently never matches, and
  # the clicks it was meant to suppress fall through to the document
  # (observed: menu clicks moving the cursor). Quillex passes `true` for that
  # reason; converting IconMenu's bounds into pane space is unfinished work.
  defp store_backed_overlay_click?(
         %State{overlay_open: %{x: x0, y: y0, width: w, height: h}},
         {x, y}
       ) do
    x >= x0 and x <= x0 + w and y >= y0 and y <= y0 + h
  end

  defp store_backed_overlay_click?(%State{overlay_open: true}, _coords), do: true

  # Nothing else suppresses a click. The geometric predecessor — "this landed
  # past the end of the clicked line's text, so it must have been meant for
  # something drawn above us" — used to live here, and it was still live for
  # store_backed hosts long after the `overlay_open` signal replaced it.
  #
  # What that cost: a click anywhere in the empty part of a document was
  # discarded, and with it the FOCUS that click should have granted. Click
  # below the last line of a file and the editor went dead to the keyboard —
  # which is most of the surface of most new files. Blank lines between
  # paragraphs were dead to the mouse for the same reason.
  #
  # Guessing from geometry cannot be made right: only the host knows whether
  # something is drawn over the pane, and the host already says so.
  defp store_backed_overlay_click?(%State{}, _coords), do: false

  # ===== SEARCH HELPER =====

  @doc """
  Finds all occurrences of a query string in the lines.
  Returns list of {line_num, col_num, matched_text} tuples.
  Line and column numbers are 1-based.
  """
  defp find_all_matches(lines, query, opts \\ []) when is_list(lines) and is_binary(query) do
    case search_pattern(query, opts) do
      {:literal, needle} ->
        lines
        # 1-based line numbers
        |> Enum.with_index(1)
        |> Enum.flat_map(fn {line, line_num} ->
          find_matches_in_line(line, needle, String.length(needle), line_num, 1, [])
        end)

      {:regex, regex} ->
        lines
        |> Enum.with_index(1)
        |> Enum.flat_map(fn {line, line_num} -> regex_matches_in_line(line, regex, line_num) end)

      :no_matches ->
        []
    end
  end

  # Case-insensitive literal search is done by lowering both sides, which is
  # only correct because the column is counted in graphemes of the LOWERED
  # line — and downcasing does not change how many graphemes a line has for
  # any script this editor claims to support.
  defp search_pattern(query, opts) do
    cond do
      Keyword.get(opts, :regex, false) ->
        flags = if Keyword.get(opts, :case_sensitive, false), do: "", else: "i"

        case Regex.compile(query, flags) do
          {:ok, regex} -> {:regex, regex}
          {:error, _} -> :no_matches
        end

      Keyword.get(opts, :case_sensitive, false) ->
        {:literal, query}

      true ->
        {:regex, Regex.compile!(Regex.escape(query), "i")}
    end
  end

  defp regex_matches_in_line(line, regex, line_num) do
    regex
    |> Regex.scan(line, return: :index)
    |> Enum.reject(fn [{_start, len} | _] -> len == 0 end)
    |> Enum.map(fn [{start, len} | _] ->
      prefix = binary_part(line, 0, start)
      matched = binary_part(line, start, len)
      {line_num, String.length(prefix) + 1, matched}
    end)
  end

  # Recursively find all matches in a single line
  defp find_matches_in_line(line, query, query_len, line_num, col, acc) do
    case :binary.match(line, query) do
      :nomatch ->
        Enum.reverse(acc)

      {start, _len} ->
        # Convert byte offset to grapheme column (1-based)
        prefix = binary_part(line, 0, start)
        grapheme_col = col + String.length(prefix)

        # Get matched text
        matched_text = String.slice(line, String.length(prefix), query_len)

        # Continue searching in remainder
        remainder_start = start + byte_size(query)
        remainder = binary_part(line, remainder_start, byte_size(line) - remainder_start)
        new_col = grapheme_col + query_len

        find_matches_in_line(remainder, query, query_len, line_num, new_col, [
          {line_num, grapheme_col, matched_text} | acc
        ])
    end
  end

  # ===== HELPER FUNCTIONS =====

  @doc """
  Insert character at cursor position.
  Handles newlines (\n) by splitting the current line.
  Automatically ensures cursor remains visible after insertion.
  """
  defp insert_char(%State{lines: lines, cursor: {line_num, col}} = state, "\n") do
    # Handle Enter key - split current line
    current_line = Enum.at(lines, line_num - 1, "")
    {before, after_cursor} = String.split_at(current_line, col - 1)

    new_lines =
      lines
      |> List.replace_at(line_num - 1, before)
      |> List.insert_at(line_num, after_cursor)

    new_state = %{
      state
      | lines: new_lines,
        cursor: {line_num + 1, 1},
        folds: reconcile_folds(state, new_lines)
    }

    new_state
    |> update_scroll_content_size()
    |> State.ensure_cursor_visible()
  end

  defp insert_char(%State{lines: lines, cursor: {line_num, col}} = state, char)
       when is_binary(char) do
    current_line = Enum.at(lines, line_num - 1, "")
    {before, after_cursor} = String.split_at(current_line, col - 1)
    new_line = before <> char <> after_cursor

    new_lines = List.replace_at(lines, line_num - 1, new_line)

    # GLFW types an emoji picker's sequence one codepoint at a time; one that
    # joins the grapheme before it (skin tone, ZWJ, combining accent) adds no
    # column (QA B-177).
    new_state = %{
      state
      | lines: new_lines,
        cursor: {line_num, String.length(before <> char) + 1}
    }

    new_state
    |> update_scroll_content_size()
    |> State.ensure_cursor_visible()
  end

  @doc """
  Delete character before cursor (Backspace).
  """
  defp delete_before_cursor(%State{cursor: {1, 1}} = state) do
    # At start of document - nothing to delete
    state
  end

  defp delete_before_cursor(%State{lines: lines, cursor: {line_num, 1}} = state) do
    # At start of line - join with previous line
    if line_num > 1 do
      prev_line = Enum.at(lines, line_num - 2)
      current_line = Enum.at(lines, line_num - 1)
      new_line = prev_line <> current_line

      new_lines =
        lines
        |> List.replace_at(line_num - 2, new_line)
        |> List.delete_at(line_num - 1)

      new_col = String.length(prev_line) + 1

      %{
        state
        | lines: new_lines,
          cursor: {line_num - 1, new_col},
          folds: reconcile_folds(state, new_lines)
      }
      |> update_scroll_content_size()
    else
      state
    end
  end

  defp delete_before_cursor(%State{lines: lines, cursor: {line_num, col}} = state) do
    # Delete character before cursor in current line
    current_line = Enum.at(lines, line_num - 1, "")
    {before, after_cursor} = String.split_at(current_line, col - 1)
    new_before = String.slice(before, 0..-2//1)
    new_line = new_before <> after_cursor

    new_lines = List.replace_at(lines, line_num - 1, new_line)

    %{state | lines: new_lines, cursor: {line_num, max(1, col - 1)}}
    |> update_scroll_content_size()
  end

  @doc """
  Delete character at cursor (Delete key).
  """
  defp delete_at_cursor(%State{lines: lines, cursor: {line_num, col}} = state) do
    current_line = Enum.at(lines, line_num - 1, "")

    if col > String.length(current_line) do
      # At end of line - join with next line
      if line_num < length(lines) do
        next_line = Enum.at(lines, line_num)
        new_line = current_line <> next_line

        new_lines =
          lines
          |> List.replace_at(line_num - 1, new_line)
          |> List.delete_at(line_num)

        %{state | lines: new_lines, folds: reconcile_folds(state, new_lines)}
        |> update_scroll_content_size()
      else
        state
      end
    else
      # Delete character at cursor
      {before, after_cursor} = String.split_at(current_line, col - 1)
      new_after = String.slice(after_cursor, 1..-1//1)
      new_line = before <> new_after

      new_lines = List.replace_at(lines, line_num - 1, new_line)

      %{state | lines: new_lines}
      |> update_scroll_content_size()
    end
  end

  @doc """
  Move cursor in specified direction.
  Automatically ensures cursor remains visible after movement.
  """
  defp move_cursor(%State{cursor: {line, col}, lines: lines} = state, :left) do
    new_state =
      if col > 1 do
        %{state | cursor: {line, col - 1}}
      else
        # At start of line - move to end of previous line
        if line > 1 do
          prev_line = Enum.at(lines, line - 2)
          %{state | cursor: {line - 1, String.length(prev_line) + 1}}
        else
          state
        end
      end

    State.ensure_cursor_visible(new_state)
  end

  defp move_cursor(%State{cursor: {line, col}, lines: lines} = state, :right) do
    current_line = Enum.at(lines, line - 1, "")

    new_state =
      if col <= String.length(current_line) do
        %{state | cursor: {line, col + 1}}
      else
        # At end of line - move to start of next line
        if line < length(lines) do
          %{state | cursor: {line + 1, 1}}
        else
          state
        end
      end

    State.ensure_cursor_visible(new_state)
  end

  # Vertical movement happens in DISPLAY space.
  #
  # With word wrap on, one source line is several visual rows, and "the line
  # above" means the row above — not the previous numbered line. The cursor is
  # still stored as a source position (that is what the buffer, undo and search
  # speak), so each move is source → display, step one row, display → source.
  #
  # The same is true of folds: the row above a fold summary is the header, not
  # whichever hidden line happens to precede it numerically.
  #
  # Precedent: scrolling was taught this in Phase 4b, when computing scroll
  # targets from source line numbers made the end of a wrapped document
  # unreachable. This is the same lesson applied to the cursor itself.
  defp move_cursor(%State{} = state, :up), do: move_display_row(state, -1)
  defp move_cursor(%State{} = state, :down), do: move_display_row(state, 1)

  defp move_display_row(%State{cursor: {line, col}, lines: lines} = state, step) do
    if display_equals_source?(state) do
      target = line + step

      {_row, goal} = active_display(state) || {line, col}

      new_state =
        if target >= 1 and target <= length(lines) do
          target_text = Enum.at(lines, target - 1, "")
          cursor = {target, min(goal, String.length(target_text) + 1)}
          %{state | cursor: cursor, goal_display_col: {cursor, {target, goal}}}
        else
          state
        end

      State.ensure_cursor_visible(new_state)
    else
      move_display_row_wrapped(state, step)
    end
  end

  defp move_display_row_wrapped(%State{cursor: cursor} = state, step) do
    alias ScenicWidgets.TextField.Renderer

    {row, goal} = active_display(state) || Renderer.source_to_display_cursor(state, cursor)
    target_row = step_over_synthetic_rows(state, row + step, step)

    new_state =
      if target_row >= 1 and target_row <= Renderer.display_row_count(state) do
        new_cursor = display_target(state, target_row, goal)
        %{state | cursor: new_cursor, goal_display_col: {new_cursor, {target_row, goal}}}
      else
        %{state | goal_display_col: {cursor, {row, goal}}}
      end

    State.ensure_cursor_visible(new_state)
  end

  # Where a run of vertical moves believes it is: the display ROW as well as
  # the goal column, stored WITH the cursor they produced.
  #
  # The row matters as much as the column. A cursor sitting at a wrap boundary
  # is genuinely ambiguous — it is both the end of one visual row and the start
  # of the next — and re-deriving the row from the cursor picks the earlier
  # one, so a second Down would compute the same target and the cursor would
  # stop dead at the boundary. Remembering the row settles it.
  #
  # Storing the cursor alongside is what makes this self-invalidating: anything
  # else that moves the cursor — a click, a word jump, an edit — leaves the two
  # disagreeing and the goal is silently forgotten. That beats clearing it from
  # every one of those call sites and missing one.
  defp active_display(%State{goal_display_col: {cursor, row_col}, cursor: cursor}), do: row_col
  defp active_display(_state), do: nil

  @doc """
  Store-backed: a `{:display_move, goal, action}` was forwarded. The widget
  moves its own cursor to the target at once, so a second Up/Down pressed
  before the store answers steps on from there instead of re-sending the
  same absolute position (QA B-184). The target is queued until the store's
  snapshot confirms it; see `settle_display_moves/2`.
  """
  def begin_display_move(%State{} = state, {target, _row_col} = goal) do
    %{
      state
      | cursor: target,
        goal_display_col: goal,
        reveal_caret_on_next_snapshot: true,
        display_moves_in_flight: (state.display_moves_in_flight || []) ++ [target]
    }
  end

  @doc """
  Which cursor a snapshot leaves the widget with, and the targets still
  unanswered. A snapshot answering an earlier move keeps the cursor on the
  newest target sent; one whose cursor matches no target means something
  else moved the caret, and the store wins.
  """
  def settle_display_moves(in_flight, cursor) do
    case Enum.drop_while(in_flight || [], &(&1 != cursor)) do
      [^cursor | [_ | _] = still_pending] -> {List.last(still_pending), still_pending}
      _answered_or_unrelated -> {cursor, []}
    end
  end

  # A row (Up/Down) refuses to leave the document; a page (Page Up/Down) stops
  # at its first or last row, as Sublime's does. Either way fold summaries and
  # filler are stepped over in the direction of travel: they are rows on
  # screen with no text to put the caret on.
  defp display_step_target(state, row, step) when abs(step) == 1,
    do: step_over_synthetic_rows(state, row + step, step)

  defp display_step_target(state, row, step) do
    last = ScenicWidgets.TextField.Renderer.display_row_count(state)
    target = (row + step) |> max(1) |> min(last)
    dir = if step > 0, do: 1, else: -1
    stepped = step_over_synthetic_rows(state, target, dir)

    if stepped >= 1 and stepped <= last,
      do: stepped,
      else: step_over_synthetic_rows(state, target, -dir)
  end

  # A page is the rows the frame shows.
  defp page_rows(%State{frame: frame} = state),
    do: max(1, trunc(frame.size.height / State.line_height(state)))

  # A folded header's "… N lines" row maps back to the header: a move onto it
  # went nowhere, and passing a fold took two presses of Down (QA B-190).
  # Filler has no text either, and comes in runs. Past the document's edge
  # there is no row at all, and the callers refuse to go there.
  defp step_over_synthetic_rows(state, target_row, step) do
    if ScenicWidgets.TextField.Renderer.row_kind(state, target_row) in [
         :fold_summary,
         :filler,
         :collapsed
       ],
       do: step_over_synthetic_rows(state, target_row + step, step),
       else: target_row
  end

  defp display_target(state, target_row, goal) do
    alias ScenicWidgets.TextField.Renderer

    clamped = min(goal, Renderer.display_row_last_col(state, target_row))
    Renderer.display_to_source_cursor(state, {target_row, clamped})
  end

  # The fast path: with no wrapping, folds or filler, a display row IS a
  # source line, and projecting the whole document on every arrow key would be
  # pure waste.
  defp display_equals_source?(%State{wrap_mode: :none} = state),
    do:
      (state.folds == nil or MapSet.size(state.folds) == 0) and
        Decorations.rows_are_lines?(state.decorations)

  defp display_equals_source?(_state), do: false

  defp move_cursor(%State{cursor: {line, col}} = state, :word_left) do
    graphemes = String.graphemes(State.get_line(state, line))
    State.ensure_cursor_visible(%{state | cursor: {line, word_start(graphemes, col - 1) + 1}})
  end

  defp move_cursor(%State{cursor: {line, col}} = state, :word_right) do
    graphemes = String.graphemes(State.get_line(state, line))
    State.ensure_cursor_visible(%{state | cursor: {line, word_end(graphemes, col - 1) + 1}})
  end

  defp move_cursor(%State{} = state, :text_start),
    do: State.ensure_cursor_visible(%{state | cursor: {1, 1}})

  defp move_cursor(%State{lines: lines} = state, :text_end) do
    last = max(length(lines), 1)
    end_col = String.length(Enum.at(lines, last - 1, "")) + 1
    State.ensure_cursor_visible(%{state | cursor: {last, end_col}})
  end

  defp move_cursor(%State{cursor: {line, _col}} = state, :line_start) do
    new_state = %{state | cursor: {line, 1}}
    State.ensure_cursor_visible(new_state)
  end

  defp move_cursor(%State{cursor: {line, _col}, lines: lines} = state, :line_end) do
    current_line = Enum.at(lines, line - 1, "")
    new_state = %{state | cursor: {line, String.length(current_line) + 1}}
    State.ensure_cursor_visible(new_state)
  end

  # ===== SELECTION HELPERS =====

  @doc """
  Move cursor with selection (Shift+Arrow).
  If no selection exists, start one at current cursor position.
  """
  defp move_cursor_with_selection(%State{selection: nil, cursor: cursor} = state, direction) do
    # Start selection at current cursor
    new_state = move_cursor(state, direction)
    %{new_state | selection: {cursor, new_state.cursor}}
  end

  defp move_cursor_with_selection(%State{selection: {anchor, _head}} = state, direction) do
    # Extend existing selection
    new_state = move_cursor(state, direction)
    %{new_state | selection: {anchor, new_state.cursor}}
  end

  @doc """
  Clear selection.
  """
  defp clear_selection(%State{} = state) do
    %{state | selection: nil}
  end

  @doc """
  Select all text in the document.
  """
  defp select_all(%State{lines: lines} = state) do
    last_line_num = length(lines)
    last_line = Enum.at(lines, last_line_num - 1, "")
    last_col = String.length(last_line) + 1

    %{state | selection: {{1, 1}, {last_line_num, last_col}}, cursor: {last_line_num, last_col}}
  end

  # Word boundaries are the ones the word-wise cursor movement uses: skip any
  # run of spaces, then the run of non-spaces. Deleting a word and stepping
  # over one therefore agree about where words begin.
  defp delete_word_before_cursor(%State{cursor: {line, col}} = state) do
    text = Enum.at(state.lines, line - 1, "")
    target = word_start(String.graphemes(text), col - 1) + 1

    if target == col do
      state
    else
      replace_span(state, line, target, col)
    end
  end

  defp delete_word_at_cursor(%State{cursor: {line, col}} = state) do
    text = Enum.at(state.lines, line - 1, "")
    target = word_end(String.graphemes(text), col - 1) + 1

    if target == col do
      state
    else
      replace_span(state, line, col, target)
    end
  end

  defp replace_span(%State{} = state, line, from_col, to_col) do
    text = Enum.at(state.lines, line - 1, "")
    before = String.slice(text, 0, from_col - 1)
    rest = String.slice(text, to_col - 1, String.length(text) - to_col + 1)

    %{
      state
      | lines: List.replace_at(state.lines, line - 1, before <> rest),
        cursor: {line, from_col},
        selection: nil
    }
  end

  defp word_start(graphemes, cursor) do
    cursor
    |> skip_left(graphemes, &(&1 == " "))
    |> skip_left(graphemes, &(&1 != " "))
  end

  defp skip_left(cursor, graphemes, condition) do
    if cursor > 0 and condition.(Enum.at(graphemes, cursor - 1)),
      do: skip_left(cursor - 1, graphemes, condition),
      else: cursor
  end

  defp word_end(graphemes, cursor) do
    cursor
    |> skip_right(graphemes, &(&1 != " "))
    |> skip_right(graphemes, &(&1 == " "))
  end

  defp skip_right(cursor, graphemes, condition) do
    if cursor < length(graphemes) and condition.(Enum.at(graphemes, cursor)),
      do: skip_right(cursor + 1, graphemes, condition),
      else: cursor
  end

  @doc """
  Delete selected text if any.
  Returns state with selection deleted and cursor at selection start.
  """
  defp delete_selection(%State{selection: nil} = state), do: state

  defp delete_selection(%State{selection: {start_pos, end_pos}} = state) do
    # Ensure start comes before end
    {start_pos, end_pos} = normalize_selection(start_pos, end_pos)
    {start_line, start_col} = start_pos
    {end_line, end_col} = end_pos

    cond do
      # Same position - nothing to delete
      start_pos == end_pos ->
        %{state | selection: nil}

      # Selection within single line
      start_line == end_line ->
        current_line = Enum.at(state.lines, start_line - 1, "")
        {before, rest} = String.split_at(current_line, start_col - 1)
        {_selected, after_sel} = String.split_at(rest, end_col - start_col)
        new_line = before <> after_sel

        new_lines = List.replace_at(state.lines, start_line - 1, new_line)

        %{
          state
          | lines: new_lines,
            cursor: start_pos,
            selection: nil,
            folds: reconcile_folds(state, new_lines)
        }

      # Multi-line selection
      true ->
        start_line_text = Enum.at(state.lines, start_line - 1, "")
        end_line_text = Enum.at(state.lines, end_line - 1, "")

        # Keep text before selection start and after selection end
        before = String.slice(start_line_text, 0, start_col - 1)
        after_sel = String.slice(end_line_text, end_col - 1, String.length(end_line_text))
        merged_line = before <> after_sel

        # Remove all lines in selection range and replace with merged line
        new_lines =
          state.lines
          |> Enum.with_index(1)
          |> Enum.reject(fn {_line, idx} -> idx > start_line and idx <= end_line end)
          |> Enum.map(fn {line, idx} ->
            if idx == start_line, do: merged_line, else: line
          end)

        %{
          state
          | lines: new_lines,
            cursor: start_pos,
            selection: nil,
            folds: reconcile_folds(state, new_lines)
        }
    end
  end

  @doc """
  Normalize selection so start comes before end.
  """
  defp normalize_selection({line1, col1} = pos1, {line2, col2} = pos2) do
    cond do
      line1 < line2 -> {pos1, pos2}
      line1 > line2 -> {pos2, pos1}
      col1 <= col2 -> {pos1, pos2}
      true -> {pos2, pos1}
    end
  end

  @doc """
  Get the currently selected text as a string.
  """
  defp get_selected_text(%State{selection: nil}), do: ""

  defp get_selected_text(%State{selection: {start_pos, end_pos}, lines: lines}) do
    {start_pos, end_pos} = normalize_selection(start_pos, end_pos)
    {start_line, start_col} = start_pos
    {end_line, end_col} = end_pos

    cond do
      # Same position - empty selection
      start_pos == end_pos ->
        ""

      # Single line selection
      start_line == end_line ->
        line = Enum.at(lines, start_line - 1, "")
        String.slice(line, start_col - 1, end_col - start_col)

      # Multi-line selection
      true ->
        lines
        |> Enum.with_index(1)
        |> Enum.filter(fn {_line, idx} -> idx >= start_line and idx <= end_line end)
        |> Enum.map(fn {line, idx} ->
          cond do
            idx == start_line ->
              String.slice(line, start_col - 1, String.length(line))

            idx == end_line ->
              String.slice(line, 0, end_col - 1)

            true ->
              line
          end
        end)
        |> Enum.join("\n")
    end
  end

  @doc """
  Insert text at cursor position (used for paste).
  Unlike insert_char which handles single characters, this handles multi-line strings
  efficiently in a single operation.
  Returns the final cursor position after all text is inserted.
  """
  defp insert_text_at_cursor(%State{lines: lines, cursor: {line, col}} = state, text)
       when is_binary(text) do
    # A one-line field keeps a pasted newline in its one line, drawn `␊`
    # (QA B-345): split, the paste became lines drawn over each other.
    paste_lines = State.text_lines(state.mode, text)

    case paste_lines do
      # Single line - simple insertion
      [single_line] ->
        current_line = Enum.at(lines, line - 1, "")
        {left_text, right_text} = String.split_at(current_line, col - 1)
        updated_line = left_text <> single_line <> right_text
        new_lines = List.replace_at(lines, line - 1, updated_line)
        # A codepoint that joins the grapheme before it (skin tone, ZWJ,
        # combining accent) adds no column (QA B-177).
        final_col = String.length(left_text <> single_line) + 1

        new_state = %{
          state
          | lines: new_lines,
            cursor: {line, final_col},
            folds: reconcile_folds(state, new_lines)
        }

        State.ensure_cursor_visible(new_state)

      # Multiple lines - efficient batch insertion
      [first_line | rest] ->
        current_line = Enum.at(lines, line - 1, "")
        {left_text, right_text} = String.split_at(current_line, col - 1)

        # First line: left_text + first_line
        first_updated = left_text <> first_line

        # Last line: last_line + right_text
        {middle_lines, [last_line]} = Enum.split(rest, -1)
        last_updated = last_line <> right_text

        # Build the new lines list
        {before_lines, after_lines} = Enum.split(lines, line - 1)
        [_current | remaining_after] = after_lines

        # Combine all parts
        new_lines =
          before_lines ++ [first_updated] ++ middle_lines ++ [last_updated] ++ remaining_after

        # Calculate final cursor position
        final_line = line + length(paste_lines) - 1
        final_col = String.length(last_line) + 1

        new_state = %{
          state
          | lines: new_lines,
            cursor: {final_line, final_col},
            folds: reconcile_folds(state, new_lines)
        }

        State.ensure_cursor_visible(new_state)
    end
  end

  # ===== SCROLL HELPERS =====

  @doc """
  Handle scroll input with smart Shift+scroll support using the Scrollable macro functions.
  When Shift is held, vertical scrolling is converted to horizontal scrolling.
  """
  defp handle_scroll_input_smart(%State{scroll: scroll} = state, delta_x, delta_y) do
    # Negate deltas for natural scrolling (scroll down = content moves up)
    new_scroll = handle_scroll_smart(scroll, -delta_x, -delta_y)

    if scroll_changed?(scroll, new_scroll) do
      {:noop, State.advance_render_window(%{state | scroll: new_scroll})}
    else
      {:noop, state}
    end
  end

  @doc """
  Handle 2D scroll input using the Scrollable macro functions.
  Supports both vertical and horizontal scrolling based on scroll direction setting.
  """
  defp handle_scroll_input_2d(%State{scroll: scroll} = state, delta_x, delta_y) do
    # Negate deltas for natural scrolling (scroll down = content moves up)
    new_scroll = handle_scroll_2d(scroll, -delta_x, -delta_y)

    if scroll_changed?(scroll, new_scroll) do
      {:noop, State.advance_render_window(%{state | scroll: new_scroll})}
    else
      {:noop, state}
    end
  end

  @doc """
  Update scroll content size based on current wrapped line count and max line width.
  Should be called after text changes that affect line count or line length.
  """
  def update_scroll_content_size(%State{} = state) do
    state = ScenicWidgets.TextField.Renderer.prepare_display_cache(state)
    %State{lines: lines, scroll: scroll, wrap_mode: wrap_mode} = state
    line_height = State.line_height(state)

    # Calculate content dimensions based on wrap mode
    {content_width, display_line_count, state} =
      case wrap_mode do
        :none ->
          # No wrapping: content width is the widest line, height is the rows
          visible_lines = visible_source_texts(state, lines)
          {max_line_width, state} = widest_line_width(state, visible_lines)

          # Add padding for cursor at end of line
          content_w = max(scroll.viewport_width, max_line_width + 40)
          {content_w, length(state.display_lines), state}

        _wrap ->
          # Word/char wrapping: content fits the viewport width; the height is
          # the projected row count. Ask the display cache rather than
          # wrapping the document here and again at render time.
          {scroll.viewport_width, length(state.display_lines), state}
      end

    # Add half line height of bottom padding so last line isn't jammed against frame edge
    bottom_padding = div(line_height, 2)
    content_height = display_line_count * line_height + bottom_padding

    new_scroll =
      Widgex.Scroll.ScrollState.update_content_size(scroll, content_width, content_height)

    # A row wider than the view brings the horizontal scrollbar over the
    # frame's foot: leave room for it under the last line too (QA B-307).
    new_scroll =
      case State.h_scrollbar_clearance(%{state | scroll: new_scroll}) do
        0 ->
          new_scroll

        bar ->
          Widgex.Scroll.ScrollState.update_content_size(
            new_scroll,
            content_width,
            content_height + bar
          )
      end

    # Update gutter width if line count changed significantly (different number of digits)
    %{state | scroll: new_scroll}
    |> State.maybe_update_gutter_width()
  end

  # ===== ROW DECORATIONS =====

  @doc """
  A decoration payload from the host (`ScenicWidgets.TextField.Decorations`),
  or nil for none. One that does not describe the text on show is refused and
  kept to be tried again when the text changes: the set already held was
  moved through every edit and is closer to right. A payload may name its
  document with a `buffer_id`; then it must be the one shown.
  """
  def put_decorations(%State{} = state, nil),
    do: show_decorations(%{state | late_decorations: nil}, nil)

  def put_decorations(%State{} = state, payload) do
    case fitting_decorations(payload, state) do
      nil -> %{state | late_decorations: payload}
      decorations -> show_decorations(%{state | late_decorations: nil}, decorations)
    end
  end

  defp fitting_decorations(nil, _state), do: nil

  defp fitting_decorations(payload, %State{} = state) do
    decorations = Decorations.new(payload)

    if describes_document?(payload, state.buffer_id) and
         Decorations.fits?(decorations, state.lines),
       do: decorations
  end

  # A field that was never told which document it shows cannot object.
  defp describes_document?(_payload, nil), do: true
  defp describes_document?(%{buffer_id: buffer_id}, shown), do: buffer_id == shown
  defp describes_document?(_payload, _shown), do: true

  defp show_decorations(%State{decorations: same} = state, same), do: state

  defp show_decorations(%State{} = state, decorations) do
    anchor = decoration_anchor(state, decorations)
    linked_scroll = if decorations, do: state.linked_scroll

    %{state | decorations: decorations, linked_scroll: linked_scroll}
    |> resize_mark_column(state)
    |> update_scroll_content_size()
    |> hold_anchor(anchor)
    |> keep_anchor(held_anchor(state))
  end

  # Wherever this has left the view, it is not the user who left the line that was
  # at its top: `keep_top_line/2` can still go back to it.
  defp keep_anchor(state, nil), do: state
  defp keep_anchor(state, held), do: rest_on_anchor(state, held)

  # Filler above the view would push the text under the reader's eyes down.
  # What stays at its height is the caret's row while the caret is in use and
  # in sight, else the row at the top of the view. An unfocused half of a
  # scroll link holds nothing: its place is where the other half puts it, once
  # it has. With the decorations gone there is nothing to be level with.
  defp decoration_anchor(%State{} = state, decorations) do
    cond do
      state.focused and not state.restored_view and State.cursor_on_screen?(state) ->
        {state.cursor, display_row(state, state.cursor)}

      state.scroll_link and state.linked_scroll != nil and decorations != nil ->
        :linked

      # At the very top the reader is shown what is above the first line.
      state.scroll.offset_y == 0 ->
        :top

      true ->
        top_row = trunc(state.scroll.offset_y / State.line_height(state)) + 1

        cursor =
          ScenicWidgets.TextField.Renderer.display_to_source_cursor(state, {top_row, 1})

        {cursor, display_row(state, cursor)}
    end
  end

  @doc """
  After settings that lay the text out in other rows (wrapping, folding, the
  width of wrapped text), what was at the top of `old_state`'s view is at the
  top of this one's.

  `top_anchor` is what that was: the place in the text, the pixels scrolled
  past the top of its row, and where the view was left with it. It is kept
  until the user scrolls away, so a view that is made narrower or lower, moved
  to show the caret, unwrapped, and then put back, is where it was.
  """
  def keep_top_line(%State{} = state, %State{} = old_state) do
    same_rows? = same_rows?(state, old_state)

    case held_anchor(old_state) do
      nil when same_rows? -> rest_on_anchor(state, anchor(old_state, top_of(old_state)))
      nil -> place(state, anchor(old_state, top_of(old_state)), same_rows?)
      held -> place(state, held, same_rows?)
    end
  end

  @doc "The view was moved for the caret's sake: that is not leaving the anchor."
  def rest_on_anchor(%State{top_anchor: {at, past, _y}} = state),
    do: rest_on_anchor(state, {at, past})

  defp rest_on_anchor(state, {at, past}),
    do: %{state | top_anchor: {at, past, state.scroll.offset_y}}

  defp place(state, {at, past} = anchor, same_rows?) do
    # Rows that are gone (filler above the line) are not scrolled past.
    past = if same_rows? or (past >= 0 and past < State.line_height(state)), do: past, else: 0
    scroll = ScrollState.clamp(%{state.scroll | offset_y: offset_of(state, at) + past})
    rest_on_anchor(%{state | scroll: scroll}, anchor)
  end

  defp same_rows?(%State{wrap_mode: wrap, folds: folds} = state, %State{
         wrap_mode: wrap,
         folds: folds,
         font: %{size: size},
         frame: old_frame
       }),
       do:
         state.font.size == size and
           (wrap == :none or state.frame.size.width == old_frame.size.width)

  defp same_rows?(_state, _old_state), do: false

  defp anchor(state, at), do: {at, state.scroll.offset_y - offset_of(state, at)}

  # A view that was not scrolled is not scrolled after, whatever is above line 1.
  defp top_of(%State{scroll: %{offset_y: 0}}), do: :start

  defp top_of(%State{} = state),
    do: ScenicWidgets.TextField.Renderer.display_to_source_cursor(state, {top_row(state), 1})

  defp offset_of(_state, :start), do: 0
  defp offset_of(state, at), do: (display_row(state, at) - 1) * State.line_height(state)

  defp held_anchor(%State{top_anchor: nil}), do: nil

  defp held_anchor(%State{top_anchor: {at, past, y}} = state) do
    cond do
      state.scroll.offset_y == y -> {at, past}
      # Rows that came or went above it have moved both together.
      at != :start and display_row(state, at) == top_row(state) -> anchor(state, at)
      true -> nil
    end
  end

  defp top_row(state), do: trunc(state.scroll.offset_y / State.line_height(state)) + 1

  # Back to where the link wants it: there may have been no room before.
  defp hold_anchor(%State{} = state, :linked), do: State.rest_on_link(state)
  defp hold_anchor(%State{} = state, :top), do: state

  defp hold_anchor(%State{scroll: scroll} = state, {cursor, old_row}) do
    moved = (display_row(state, cursor) - old_row) * State.line_height(state)
    %{state | scroll: ScrollState.clamp(%{scroll | offset_y: scroll.offset_y + moved})}
  end

  @doc """
  What of the view is worth keeping while another document is shown: where it
  is scrolled to and what is folded. The filler above is not counted, and the
  lines collapsed above are, since both are the host's and may be gone, or be more, when the document comes back.

  `top` is the same place in the text's own terms, for when the document comes
  back wrapped or folded otherwise: `restore_top/2` goes there.
  """
  def stored_view(%State{scroll: scroll} = state) do
    %{
      top: held_anchor(state) || anchor(state, top_of(state)),
      offset_x: scroll.offset_x,
      offset_y: scroll.offset_y - filler_above(state) + collapsed_above(state),
      folds: state |> State.own_folds() |> MapSet.to_list()
    }
  end

  @doc "To the `top` of a stored view, however the text is laid out now."
  def restore_top(%State{} = state, {_at, _past} = top), do: place(state, top, false)

  defp filler_above(%State{scroll: %{offset_y: offset_y}} = state) do
    alias ScenicWidgets.TextField.Renderer
    line_height = State.line_height(state)

    if Decorations.any_fill?(state.decorations) do
      top_row = trunc(offset_y / line_height) + 1
      {line, _col} = Renderer.display_to_source_cursor(state, {top_row, 1})

      filler =
        Enum.sum(for {at, rows} <- Decorations.fill(state.decorations), at <= line, do: rows)

      case Renderer.row_kind(state, top_row) do
        # In the middle of filler, the view that is kept starts at the line below.
        :filler -> offset_y - (display_row(state, {line, 1}) - 1 - filler) * line_height
        _text -> filler * line_height
      end
    else
      0
    end
  end

  # What the lines hidden above the view would add to its height.
  defp collapsed_above(%State{} = state) do
    alias ScenicWidgets.TextField.Renderer

    case Decorations.collapsed(state.decorations) do
      none when map_size(none) == 0 ->
        0

      collapsed ->
        top = Renderer.display_to_source_line(state, top_row(state))

        State.line_height(state) *
          Enum.sum(for {first, %{count: count}} <- collapsed, first < top, do: count - 1)
    end
  end

  defp display_row(state, cursor),
    do: state |> ScenicWidgets.TextField.Renderer.source_to_display_cursor(cursor) |> elem(0)

  @doc """
  The decorations after the text went from `old_state`'s to `new_state`'s in an
  edit: moved with their lines, or replaced by a payload that was waiting for
  this text. The caller resizes the content.
  """
  def carry_decorations(%State{lines: lines}, %State{lines: lines} = new_state), do: new_state

  def carry_decorations(%State{} = old_state, %State{} = new_state) do
    case fitting_decorations(new_state.late_decorations, new_state) do
      nil ->
        moved =
          Decorations.shift_after_edit(new_state.decorations, old_state.lines, new_state.lines)

        resize_mark_column(%{new_state | decorations: moved}, old_state)

      decorations ->
        resize_mark_column(
          %{new_state | decorations: decorations, late_decorations: nil},
          old_state
        )
    end
  end

  @doc """
  The decorations when another document is shown: a payload that was waiting
  for it, or none. The caller resizes the content.
  """
  def switch_decorations(%State{} = old_state, %State{} = new_state) do
    decorations = fitting_decorations(new_state.late_decorations, new_state)

    resize_mark_column(
      %{new_state | decorations: decorations, late_decorations: nil},
      old_state
    )
  end

  @doc "An annotation payload from the host, taken or kept back as decorations are."
  def put_annotations(%State{} = state, payload) do
    case fitting_annotations(payload, state) do
      nil when payload != nil ->
        %{state | late_annotations: payload}

      annotations ->
        resize_annotations(%{state | late_annotations: nil, annotations: annotations}, state)
    end
  end

  @doc "The annotations after an edit, as `carry_decorations/2`."
  def carry_annotations(%State{lines: lines}, %State{lines: lines} = new_state), do: new_state

  def carry_annotations(_old_state, %State{annotations: nil, late_annotations: nil} = new_state),
    do: new_state

  def carry_annotations(%State{} = old_state, %State{} = new_state) do
    case fitting_annotations(new_state.late_annotations, new_state) do
      nil ->
        shift = &Annotations.shift_after_edit(&1, old_state.lines, new_state.lines)
        %{new_state | annotations: shift.(new_state.annotations)}

      annotations ->
        resize_annotations(
          %{new_state | annotations: annotations, late_annotations: nil},
          old_state
        )
    end
    |> drop_annotation_hover()
  end

  @doc "The annotations when another document is shown, as `switch_decorations/2`."
  def switch_annotations(%State{} = old_state, %State{} = new_state) do
    annotations = fitting_annotations(new_state.late_annotations, new_state)

    %{new_state | annotations: annotations, late_annotations: nil}
    |> drop_annotation_hover()
    |> resize_annotations(old_state)
  end

  @doc "The pointer is not on them, or what it is on has changed."
  def drop_annotation_hover(state), do: %{state | annotation_hover: nil, annotation_tip: nil}

  defp fitting_annotations(nil, _state), do: nil

  defp fitting_annotations(payload, state) do
    annotations = Annotations.new(payload)

    if describes_document?(payload, state.buffer_id) and
         Annotations.fits?(annotations, state.lines),
       do: annotations
  end

  # The column takes its width from the text, which may wrap otherwise then.
  defp resize_annotations(state, old_state) do
    if State.annotation_width(state) == State.annotation_width(old_state) do
      state
    else
      state
      |> State.recalculate_line_number_width()
      |> State.recalculate_scroll_viewport()
      |> update_scroll_content_size()
      |> ScenicWidgets.TextField.Renderer.prepare_display_cache()
    end
  end

  # The mark column comes and goes with the decorations, and takes its width
  # from the text.
  defp resize_mark_column(%State{decorations: new} = state, %State{decorations: old}) do
    if is_nil(new) == is_nil(old),
      do: state,
      else: state |> State.recalculate_line_number_width() |> State.recalculate_scroll_viewport()
  end

  # Nothing folded: every source line is visible. Skip the projection, which
  # scans the whole document for foldable lines.
  defp visible_source_texts(%State{} = state, lines) do
    folds = state.folds || MapSet.new()

    if MapSet.size(folds) == 0 do
      lines
    else
      ScenicWidgets.TextField.Folding.projection(lines, folds)
      |> Enum.flat_map(fn
        {_line, text, 0} -> [text]
        {_line, text, count} -> [text, fold_summary_line(text, count, state.tab_width || 2)]
      end)
    end
  end

  # Measuring a line goes through FontMetrics (options validation, a charlist,
  # a lookup per codepoint). An edit changes one line, but this runs on every
  # keystroke; without the memo a 100,000-line file re-measured every line per
  # key and the pane drew each key a second behind the buffer (QA B-113).
  # Only new lines are added: rebuilding a 100,000-entry map per key cost
  # more than the lookups. Lines that edits replaced stay until the memo
  # holds twice the document's lines, then it starts afresh.
  defp widest_line_width(%State{} = state, lines) do
    layout_key = {state.font, state.tab_width}
    limit = 2 * length(lines) + 1024

    previous =
      case state.width_memo do
        {^layout_key, memo} when map_size(memo) <= limit -> memo
        _ -> %{}
      end

    {widest, memo} =
      Enum.reduce(lines, {0, previous}, fn line, {widest, memo} ->
        case memo do
          %{^line => width} ->
            {max(widest, width), memo}

          _ ->
            width = State.string_width(state, line)
            {max(widest, width), Map.put(memo, line, width)}
        end
      end)

    {widest, %{state | width_memo: {layout_key, memo}}}
  end

  defp reconcile_folds(state, new_lines) do
    ScenicWidgets.TextField.Folding.reconcile_after_edit(
      state.folds || MapSet.new(),
      state.lines,
      new_lines
    )
  end

  defp fold_summary_line(text, count, tab_width) do
    leading =
      case Regex.run(~r/^[\t ]*/, text) do
        [indent] -> indent
        _ -> ""
      end

    leading <>
      String.duplicate(" ", tab_width) <> "… #{count} #{if count == 1, do: "line", else: "lines"}"
  end

  # One viewport towards the side of the thumb a track click landed on.
  defp page_towards(%State{scroll: scroll} = state, :y, side) do
    delta = if side == :before, do: -scroll.viewport_height, else: scroll.viewport_height
    new_scroll = ScrollState.clamp(%{scroll | offset_y: scroll.offset_y + delta})
    State.advance_render_window(%{state | scroll: new_scroll})
  end

  defp page_towards(%State{scroll: scroll} = state, :x, side) do
    delta = if side == :before, do: -scroll.viewport_width, else: scroll.viewport_width
    new_scroll = ScrollState.clamp(%{scroll | offset_x: scroll.offset_x + delta})
    State.advance_render_window(%{state | scroll: new_scroll})
  end

  defp drag_offset(start_offset, pointer_delta, track_length, content_size, viewport_size) do
    thumb_length = ScrollController.thumb_length(track_length, content_size, viewport_size)
    max_offset = max(content_size - viewport_size, 0)

    ScrollController.drag_offset(
      start_offset,
      pointer_delta,
      track_length,
      thumb_length,
      max_offset
    )
  end
end
