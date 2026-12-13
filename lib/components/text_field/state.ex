defmodule ScenicWidgets.TextField.State do
  @moduledoc """
  State management for the TextField component.

  Supports both single-line and multi-line text editing with configurable
  wrapping, scrolling, line numbers, and interaction modes.
  """

  use Widgex.Scrollable
  require Logger
  alias ScenicWidgets.TextField.Wrapping

  defstruct [
    # Core
    # Widgex.Frame for positioning/sizing
    :frame,
    # Dimmed prompt drawn while a single-line field is empty
    :placeholder,
    # List of strings: ["line 1", "line 2", ...]
    :lines,
    # The lines the host last gave (`:initial_text`). A field whose lines
    # differ from these holds a draft the host has not seen saved.
    :seeded_lines,
    # The focus the host last asked for (`:focused`).
    :seeded_focused,
    # {line, col} tuple (1-indexed)
    :cursor,
    # Component ID (for events)
    :id,

    # Display
    # Boolean, whether component has focus
    :focused,
    # System.monotonic_time when focus was gained (for debouncing)
    :focus_time,
    # Codepoints arriving this many ms after focus_time are dropped (0: none)
    :focus_debounce_ms,
    # Boolean, for blink animation
    :cursor_visible,
    # Erlang timer reference
    :cursor_timer,
    # :cursor (thin line) | :block (full char) | :hidden
    :cursor_mode,

    # Configuration
    # :single_line | :multi_line
    :mode,

    # Input Mode - CRITICAL for correct input routing!
    # :direct        - TextField requests and handles all keyboard input directly.
    #                  ⚠️ Will intercept global shortcuts! Use only when TextField
    #                  is the sole input handler (forms, simple editors).
    # :external      - TextField does NOT handle input. Parent app routes input
    #                  through its own system (Fluxus/Redux) and updates buffer.
    #                  Use for apps with global shortcuts (Flamelex, Vim-mode).
    # :store_backed - TextField handles input but syncs state with Buffer.Process.
    #                  Use when you want direct input but external state management.
    :input_mode,
    # Boolean
    :show_line_numbers,
    :show_matching_brace,
    :highlight_current_line,
    :highlight_current_column,
    # Pixels (default 40)
    :line_number_width,
    # Number of spaces per tab (default 4)
    :tab_width,
    # %{name: atom, size: int, metrics: FontMetrics | nil}
    :font,
    # Pixels from one row's baseline to the next (default: the font size)
    :line_height,
    # %{text:, background:, cursor:, line_numbers:, border:, focused_border:}
    :colors,
    # Which edges get the 1px border line (default all four)
    :border_sides,
    # Host says an overlay (menu/dialog) owns the pointer — ignore clicks
    :overlay_open,
    # Host says something drawn over the field owns the clicks inside its
    # frame; keys still reach it (the `click_shield:` option)
    :click_shield,
    # Host says something drawn over the field owns the keys: none reach
    # it, Escape included (the `key_shield:` option)
    :key_shield,
    # Tell the host where the caret row is whenever it moves while focused
    # (`{:caret_moved, id, %{y: y, height: h}}`, y from the frame's top), so
    # a host that scrolls the field can keep the caret in view (the
    # `report_caret:` option, Merlinex M-53)
    :report_caret,
    # Shift+Tab in a multi-line field unindents (the default, Merlinex M-592).
    # A host that walks its fields with Tab and Shift+Tab sets
    # `shift_tab_unindents: false`: the field then leaves the key alone, so
    # one press walks and does not also change the text of the field it
    # leaves (Merlinex M-613, F-509)
    :shift_tab_unindents,
    # A single-line field that is not focused draws its text from the start,
    # cut with "…" where it no longer fits, instead of wherever the editor
    # last scrolled it (`ellipsis:` option, Merlinex M-37). Focus draws the
    # whole line again, scrolled to the caret.
    :ellipsis,
    # Take a press only where the hit test gives it to this field
    :hit_test_press,
    # A single-line field sends `{:backspace_on_empty, id}` for a Backspace
    # press while it holds no text (`backspace_on_empty:` option, Merlinex
    # M-548): a tag field's host takes off the last tag chip
    :backspace_on_empty,
    # Right-click menu anchored in the line-number gutter.
    :gutter_menu,
    :gutter_menu_theme,
    :fold_level,

    # Buffer-backed mode (when input_mode == :store_backed)
    # Buffer store process: pid or via-tuple (GenServer.cast target)
    :dispatch,
    # Scenic.PubSub source atom publishing buffer state snapshots
    :source,
    # UUID of the document currently shown — used to detect buffer SWITCHES
    :buffer_id,

    # Interaction
    # Boolean (allow editing)
    :editable,
    # Boolean (allow text selection)
    :selectable,

    # Text Wrapping & Scrolling
    # Should Enter copy the current line's leading whitespace onto the new
    # line? Editors disagree about this and people feel strongly, so it is the
    # host's call — and the widget expresses it as a different ACTION rather
    # than as a flag the backend has to carry.
    :auto_indent,
    # :none | :word | :char
    :wrap_mode,
    # Widgex.Scroll.ScrollState (replaces manual scroll offsets)
    :scroll,
    # :auto | {:fixed_lines, n} | {:fixed_pixels, n}
    :height_mode,
    # Calculated from frame height and height_mode
    :max_visible_lines,
    # Number of lines to render outside viewport (default 96). A generous
    # retained window keeps wheel events on the translate-only fast path.
    :viewport_buffer_lines,
    # Buffered display-row window currently materialized in the graph.
    # It advances only when the viewport leaves it, not on every wheel tick.
    :render_window,
    # Derived folded/wrapped rows. Recomputed only when document/layout inputs
    # change; scrolling must never project the whole document again.
    :display_cache_key,
    :display_lines,
    :display_line_mapping,
    # {layout_key, %{line_text => wrapped_segments}} from the last projection,
    # so an edit re-wraps the lines it touched and looks the rest up.
    :wrap_memo,
    # The display column a run of vertical moves is aiming at.
    #
    # It cannot be re-derived from the cursor on each move: stepping through a
    # short row would clip it, and the column would ratchet leftward instead of
    # coming back on the next long row. Set by the first Up/Down of a run and
    # cleared by anything that moves the cursor horizontally or edits.
    :goal_display_col,
    # MapSet of folded source-line headers (view state)
    :folds,
    # Fold header currently under the pointer in the line-number gutter.
    :fold_hover_line,

    # Legacy scroll fields (deprecated - use :scroll instead)
    # :none | :vertical | :horizontal | :both (for backwards compat)
    :scroll_mode,
    # Vertical scroll in pixels (for backwards compat)
    :vertical_scroll_offset,
    # Horizontal scroll in pixels (for backwards compat)
    :horizontal_scroll_offset,

    # Advanced (future)
    # {start, end} for text selection
    :selection,
    # Limit lines (nil = unlimited)
    :max_lines,
    # Milliseconds
    :cursor_blink_rate,
    # Boolean
    :show_scrollbars,
    # Pixels
    :scrollbar_width,

    # Scrollbar drag state
    # Which scrollbar is being dragged: :x | :y | nil
    :scrollbar_drag,
    # {x, y} mouse position when drag started
    :scrollbar_drag_start,
    # Starting scroll offset when drag started
    :scrollbar_drag_offset,

    # Text selection drag state (for click-and-drag selection)
    # true when dragging to select text, nil otherwise
    :text_drag,
    # {line, col} where text drag started
    :text_drag_start,
    # {{line, start_col}, {line, end_col}} of the word a double-click
    # selected while its press is held: the drag then extends by whole
    # words from it (Merlinex M-530); nil for a drag by characters
    :text_drag_word,

    # Double-click detection
    # System.monotonic_time(:millisecond) of last click
    :last_click_time,
    # {line, col} of last click for double-click detection
    :last_click_pos,
    # :double right after a double-click (on a word or on whitespace), so a
    # third press on the same place within the double-click time selects the
    # whole line (a triple-click)
    :last_click_selected,

    # Syntax/structural highlighting. `highlights` is what a highlight source
    # last published for THIS document: %{line_no => {line_text, spans}} with
    # spans [{start_idx, end_idx, class}] in 0-based graphemes, end exclusive.
    # `highlight_styles` maps a class to how it is drawn:
    # %{font: face_atom | nil, underline: boolean, fill: color | nil}.
    # A row is styled only while its current text equals the published text,
    # so a lexer that lags typing can never colour the wrong characters.
    :highlight_source,
    :highlights,
    :highlight_styles,

    # Search state
    # Current search string (nil = not searching)
    :search_query,
    # List of {line, col, match_text} tuples
    :search_matches,
    # Index into search_matches (0-based)
    :search_current_index,

    # Undo/Redo state
    # List of {lines, cursor} snapshots (most recent first)
    :undo_stack,
    # List of {lines, cursor} snapshots (most recent first)
    :redo_stack,
    # Maximum undo stack size (default 100)
    :undo_max_size,
    # `{:typing | :backspace | :delete, cursor}` while a run of typed
    # characters, Backspaces or Deletes is one undo step (see
    # push_run_undo/2), nil otherwise
    :undo_group,
    :undo_keys
  ]

  @type t :: %__MODULE__{}

  @doc """
  Create new state from Frame or config map.

  ## Examples

      # Minimal - just a frame
      State.new(%{frame: frame})

      # With configuration
      State.new(%{
        frame: frame,
        initial_text: "Hello\\nWorld",
        mode: :multi_line,
        show_line_numbers: true
      })
  """
  def new(%{frame: %Widgex.Frame{} = frame} = data) do
    alias Widgex.Structs.Dimensions

    data = normalize_legacy_store_params(data)

    font_config = Map.get(data, :font) || default_font()
    font = ensure_font_metrics(font_config)
    lines = parse_initial_text(data)
    # A one-line field never wraps, whatever it was told. Wrapping is what
    # makes a long query spill onto a second row the field has no room for —
    # and it is also what switches OFF horizontal scrolling, since the code
    # that keeps the cursor in view only tracks an x offset when nothing
    # wraps. So the query ran off the end, over its neighbours, and then
    # folded onto a line nobody could see.
    wrap_mode =
      case Map.get(data, :mode, :multi_line) do
        :single_line -> :none
        _ -> Map.get(data, :wrap_mode, :word)
      end

    show_line_numbers = Map.get(data, :show_line_numbers, false)

    # Calculate dynamic gutter width based on line count
    line_number_width = gutter_width(show_line_numbers, lines, font)

    # Calculate the content frame (excluding line numbers if shown)
    # IMPORTANT: Must create a proper Dimensions struct so .box is correct
    content_frame =
      if show_line_numbers do
        content_width = frame.size.width - line_number_width
        %{frame | size: Dimensions.new({content_width, frame.size.height})}
      else
        frame
      end

    # Determine scroll direction based on wrap mode:
    # - :word or :char wrap → vertical only (content wraps horizontally)
    # - :none → both directions (no wrapping, need horizontal scroll)
    scroll_direction =
      case wrap_mode do
        :none -> :both
        # :word or :char
        _ -> :vertical
      end

    # Calculate initial content size
    # For wrapped modes, content_height depends on display line count, not source line count
    content_width = calculate_content_width(lines, font, content_frame, wrap_mode)
    # A `line_height:` is whole pixels; anything else (a float, nil) crashes
    # here rather than being drawn at the font size behind the host's back.
    line_height =
      case Map.fetch(data, :line_height) do
        {:ok, line_height} when is_integer(line_height) and line_height > 0 -> line_height
        :error -> font.size
      end

    content_height = calculate_content_height(lines, font, line_height, content_frame, wrap_mode)

    viewport_buffer_lines = Map.get(data, :viewport_buffer_lines, 96)
    max_visible_lines = calculate_max_lines(frame, line_height)

    %__MODULE__{
      frame: frame,
      lines: lines,
      seeded_lines: lines,
      seeded_focused: Map.get(data, :focused, false),
      cursor: Map.get(data, :initial_cursor, {1, 1}),
      id: Map.get(data, :id),

      # Display
      focused: Map.get(data, :focused, false),
      focus_time:
        if(Map.get(data, :focused, false), do: System.monotonic_time(:millisecond), else: nil),
      # See "Keys right after focus" in TextField's moduledoc.
      focus_debounce_ms: Map.get(data, :focus_debounce_ms, 50),
      cursor_visible: true,
      cursor_timer: nil,
      cursor_mode: Map.get(data, :cursor_mode, :cursor),

      # Configuration
      mode: Map.get(data, :mode, :multi_line),
      input_mode: Map.get(data, :input_mode, :direct),
      show_line_numbers: show_line_numbers,
      show_matching_brace: Map.get(data, :show_matching_brace, true),
      highlight_current_line: Map.get(data, :highlight_current_line, false),
      highlight_current_column: Map.get(data, :highlight_current_column, false),
      line_number_width: line_number_width,
      tab_width: Map.get(data, :tab_width, 4),
      font: font,
      line_height: line_height,
      colors: Map.get(data, :colors) || default_colors(),
      # A one-line field embedded in a pane has no room for a caption beside
      # it, so it says what it is for itself.
      placeholder: Map.get(data, :placeholder),
      border_sides: Map.get(data, :border_sides, [:top, :right, :bottom, :left]),
      overlay_open: Map.get(data, :overlay_open, false),
      click_shield: Map.get(data, :click_shield, false),
      key_shield: Map.get(data, :key_shield, false),
      report_caret: Map.get(data, :report_caret, false),
      shift_tab_unindents: Map.get(data, :shift_tab_unindents, true),
      ellipsis: Map.get(data, :ellipsis, false),
      hit_test_press: Map.get(data, :hit_test_press, false),
      backspace_on_empty: Map.get(data, :backspace_on_empty, false),
      gutter_menu: nil,
      gutter_menu_theme: Map.get(data, :gutter_menu_theme),
      fold_level: Map.get(data, :fold_level, 1),

      # Buffer-backed mode
      dispatch: Map.get(data, :dispatch),
      source: Map.get(data, :source),
      buffer_id: Map.get(data, :buffer_id),

      # Interaction
      editable: Map.get(data, :editable, true),
      selectable: Map.get(data, :selectable, true),

      # Text Wrapping & Scrolling
      auto_indent: Map.get(data, :auto_indent, true),
      wrap_mode: wrap_mode,
      scroll:
        init_scroll(scroll_viewport(content_frame),
          direction: scroll_direction,
          content_height: content_height,
          content_width: content_width,
          initially_visible: Map.get(data, :show_scrollbars, true)
        ),
      height_mode: Map.get(data, :height_mode, :auto),
      max_visible_lines: max_visible_lines,
      viewport_buffer_lines: viewport_buffer_lines,
      render_window: {1, max_visible_lines + viewport_buffer_lines},
      display_cache_key: nil,
      display_lines: nil,
      display_line_mapping: nil,
      wrap_memo: nil,
      folds: Map.get(data, :folds, MapSet.new()) |> normalize_folds(),
      fold_hover_line: nil,

      # Legacy fields (for backwards compatibility during transition)
      scroll_mode: Map.get(data, :scroll_mode, :both),
      vertical_scroll_offset: 0,
      horizontal_scroll_offset: 0,

      # Advanced
      #
      # `initial_selection: :all` starts with the text selected, so the first
      # character typed replaces it. A field seeded with a guess — the word
      # under the cursor, the last thing searched for — otherwise makes you
      # notice the guess and delete it before typing what you wanted.
      selection: initial_selection(data, lines),
      max_lines: Map.get(data, :max_lines),
      cursor_blink_rate: Map.get(data, :cursor_blink_rate, 500),
      show_scrollbars: Map.get(data, :show_scrollbars, true),
      scrollbar_width: Map.get(data, :scrollbar_width, 12),

      # Scrollbar drag state
      scrollbar_drag: nil,
      scrollbar_drag_start: nil,
      scrollbar_drag_offset: nil,

      # Highlighting
      highlight_source: Map.get(data, :highlight_source),
      highlights: nil,
      highlight_styles: Map.get(data, :highlight_styles, %{}),

      # Search state
      search_query: nil,
      search_matches: [],
      search_current_index: 0,

      # Undo/Redo state
      undo_stack: [],
      redo_stack: [],
      undo_max_size: Map.get(data, :undo_max_size, 100),
      undo_group: nil,
      # `undo_keys: true` has a direct-mode field answer Ctrl+Z and
      # Ctrl+Shift+Z itself. Off by default: a host that already routes the
      # chord (the search bar sends it to the document; others send the field
      # `{:action, :undo}`) would otherwise undo twice. A store-backed field
      # binds the keys either way.
      undo_keys: Map.get(data, :undo_keys, false)
    }
    # If first_visible_line is provided, adjust scroll to show that line at the top
    |> maybe_restore_scroll_position(data, content_frame)
    |> caret_into_view_at_start(data)
  end

  # A one-line field made with a text wider than itself and its caret at the
  # end (`initial_cursor`) opens scrolled to that caret, as a host's put
  # does (`caret_into_view_on_host_text/2`): it opened on the text's start,
  # with no caret drawn, and the first key jumped the view to the end
  # (Merlinex M-702 item 5, F-613).
  #
  # A multi-line field made focused does the same, so a long note opened for
  # typing shows its caret (Merlinex M-702 item 8, F-621: the first key
  # jumped the view down to it). Unfocused, or given a `first_visible_line`,
  # it opens where it did: at its top, or on that line.
  defp caret_into_view_at_start(%__MODULE__{mode: :single_line} = state, _data), do: ensure_cursor_visible(state)

  defp caret_into_view_at_start(%__MODULE__{mode: :multi_line, focused: true} = state, data) do
    case Map.get(data, :first_visible_line) do
      nil -> ensure_cursor_visible(state)
      _line -> state
    end
  end

  defp caret_into_view_at_start(state, _data), do: state

  # The scroll's viewport is at least 1 x 1, as `recalculate_scroll_viewport/1`
  # keeps it on a resize: a field made with no room (a host's 0-wide frame,
  # Merlinex M-575) otherwise divides by a 0 viewport when it draws its
  # scrollbar thumbs, on every key.
  defp scroll_viewport(%Widgex.Frame{size: size} = frame) do
    %{frame | size: Widgex.Structs.Dimensions.new({max(size.width, 1), max(size.height, 1)})}
  end

  defp normalize_folds(%MapSet{} = folds), do: folds
  defp normalize_folds(folds) when is_list(folds), do: MapSet.new(folds)
  defp normalize_folds(_), do: MapSet.new()

  # Restore scroll position to show first_visible_line at the top of viewport
  defp maybe_restore_scroll_position(state, data, content_frame) do
    case Map.get(data, :first_visible_line) do
      nil ->
        state

      target_line when is_integer(target_line) and target_line >= 1 ->
        # Calculate the pixel offset for the target line
        # For wrapped text, we need to count display lines before the target
        target_offset_y = calculate_line_offset(state, target_line, content_frame)

        # Clamp the offset to valid range
        max_offset_y = max(0, state.scroll.content_height - state.scroll.viewport_height)
        clamped_offset_y = min(target_offset_y, max_offset_y) |> max(0)

        # Update scroll state with the new offset
        new_scroll = %{state.scroll | offset_y: clamped_offset_y}
        %{state | scroll: new_scroll}

      _ ->
        state
    end
  end

  # Calculate the pixel offset to show a given source line at the top
  defp calculate_line_offset(state, target_line, content_frame) do
    line_height = line_height(state)

    case state.wrap_mode do
      :none ->
        # Simple: each source line is one display line
        (target_line - 1) * line_height

      _wrap ->
        # Wrapped: need to count display lines for all source lines before target
        max_width = wrap_width(content_frame.size.width)

        # Sum up display lines for lines 1 to (target_line - 1)
        display_lines_before =
          state.lines
          |> Enum.take(target_line - 1)
          |> Enum.map(fn line ->
            count_wrapped_lines_init(line, state.font, max_width, state.wrap_mode)
          end)
          |> Enum.sum()

        display_lines_before * line_height
    end
  end

  defp calculate_content_height(lines, font, line_height, frame, wrap_mode) do
    # Add half line height of bottom padding so last line isn't jammed against frame edge
    bottom_padding = div(line_height, 2)

    display_line_count =
      case wrap_mode do
        :none ->
          # No wrapping: each source line is one display line
          length(lines)

        _wrap ->
          # Word/char wrapping: each source line may wrap into multiple display lines
          # Account for padding and scrollbar in available width
          max_width = wrap_width(frame.size.width)

          lines
          |> Enum.map(fn line -> count_wrapped_lines_init(line, font, max_width, wrap_mode) end)
          |> Enum.sum()
      end

    display_line_count * line_height + bottom_padding
  end

  # Count how many display lines a single source line will wrap into (used during init)
  # This is a simplified version that doesn't require the full State struct
  defp count_wrapped_lines_init(line, font, max_width, wrap_mode) do
    measure = &measure_string_width(&1, font)

    case wrap_mode do
      :char -> Wrapping.character(line, max_width, measure)
      :word -> Wrapping.word(line, max_width, measure)
    end
    |> length()
  end

  # Measure string width using FontMetrics if available, fallback to approximation
  defp measure_string_width(str, font) do
    case font do
      %{metrics: %FontMetrics{} = metrics, size: size} ->
        FontMetrics.width(str, size, metrics)

      %{size: size} ->
        # Fallback to monospace approximation
        String.length(str) * trunc(size * 0.6)
    end
  end

  defp calculate_content_width(lines, font, frame, wrap_mode) do
    case wrap_mode do
      :none ->
        # Measure actual longest line using FontMetrics if available
        {max_line_width, _longest_line_num, _longest_line_chars} =
          lines
          |> Enum.with_index(1)
          |> Enum.map(fn {line, idx} ->
            width =
              case font do
                %{metrics: %FontMetrics{} = metrics, size: size} ->
                  FontMetrics.width(line, size, metrics)

                %{size: size} ->
                  # Fallback to monospace approximation
                  String.length(line) * trunc(size * 0.6)
              end

            {width, idx, String.length(line)}
          end)
          |> Enum.max_by(fn {w, _, _} -> w end, fn -> {0, 0, 0} end)

        content_w = max(frame.size.width, max_line_width + 40)

        content_w

      _ ->
        # Wrapped content fits within frame
        frame.size.width
    end
  end

  defp initial_selection(%{initial_selection: :all}, [line]) when line != "",
    do: {{1, 1}, {1, String.length(line) + 1}}

  defp initial_selection(_data, _lines), do: nil

  defp parse_initial_text(%{initial_text: text}) when is_bitstring(text) do
    String.split(text, "\n")
  end

  defp parse_initial_text(_) do
    # Default to empty
    [""]
  end

  # Accept the pre-rename store params from older callers:
  # buffer_source -> source, buffer_controller -> dispatch,
  # input_mode: :buffer_backed -> :store_backed
  defp normalize_legacy_store_params(data) do
    data =
      case Map.get(data, :input_mode) do
        :buffer_backed -> Map.put(data, :input_mode, :store_backed)
        _ -> data
      end

    data
    |> rename_key(:buffer_source, :source)
    |> rename_key(:buffer_controller, :dispatch)
  end

  defp rename_key(data, old, new) do
    case Map.fetch(data, old) do
      {:ok, value} -> data |> Map.delete(old) |> Map.put_new(new, value)
      :error -> data
    end
  end

  defp default_font do
    %{name: :roboto_mono, size: 20, metrics: nil}
  end

  @doc """
  Ensure font has metrics loaded. If metrics are nil but a path is provided,
  load metrics from the TTF file using TruetypeMetrics.

  Font config can include:
  - `name` - Font name (atom)
  - `size` - Font size (integer)
  - `metrics` - Pre-loaded FontMetrics struct (optional)
  - `path` - Path to TTF file for loading metrics (optional)
  """
  def ensure_font_metrics(%{metrics: %FontMetrics{}} = font), do: font

  def ensure_font_metrics(%{path: path} = font) when is_binary(path) do
    case TruetypeMetrics.load(path) do
      {:ok, metrics} ->
        Map.put(font, :metrics, metrics)

      {:error, reason} ->
        raise "Failed to load font metrics from #{path}: #{inspect(reason)}"
    end
  end

  def ensure_font_metrics(%{name: name} = _font) do
    raise "FontMetrics not available for font #{inspect(name)}. Either provide pre-loaded metrics or a path to the TTF file."
  end

  @default_colors %{
    text: :white,
    # What an empty field says it is for. Dim enough to read as a prompt
    # rather than as something someone typed.
    placeholder: {130, 130, 130},
    background: {30, 30, 30},
    cursor: :white,
    line_numbers: {100, 100, 100},
    border: {60, 60, 60},
    focused_border: {100, 150, 200},
    selection: {70, 130, 180, 180},
    search_match: {255, 255, 0, 120},
    search_current_match: {255, 165, 0, 180},
    matching_brace: {255, 215, 0},
    cursor_guide: {255, 215, 0, 30},
    scrollbar_track: {80, 80, 80, 200},
    scrollbar_thumb: {160, 160, 160, 255}
  }

  # Every colour the field draws with, in one map. A host that supplies only
  # some keys keeps these for the rest, so an existing caller sees no change.
  defp default_colors, do: @default_colors

  @doc """
  One of the field's colours, falling back to the built-in default.

  Themed hosts pass a full palette; everyone else passes none, or the few keys
  they care about. Reading through here is what lets both work.
  """
  def color(%__MODULE__{colors: colors}, key) when is_map(colors),
    do: Map.get(colors, key) || Map.fetch!(@default_colors, key)

  defp calculate_max_lines(frame, line_height) do
    trunc(frame.size.height / line_height)
  end

  # ===== KEYBOARD OWNERSHIP TRANSITIONS (PURE) =====
  #
  # Public so unit tests can pin them directly; the component's handle_put/2
  # clauses are thin wrappers that also touch Scenic (capture/release input,
  # push the graph).

  @doc """
  Fold a host's new props into a running field, as `handle_update/3` does
  when a host re-renders a field it names.

  `fresh` is `new/1` of the new props. The host's props win (frame, colours,
  font, editable), with two exceptions:

  - the text. A field still being edited whose lines differ from what the
    host last gave holds a draft the host has not seen saved, and it keeps
    it, with its caret, selection and undo history. Otherwise the host's
    text wins; when that text is what the field already shows, the caret
    and history stay too.
  - the focus. A click moves focus without the host, so a host repeating
    the focus it asked for last time is not asking to move it: the field
    keeps its own. Only a change in what the host asks for moves it.

  The scroll is carried over and its timer reference kept; the caller
  recomputes the layout and starts or stops the timer.
  """
  def take_update(%__MODULE__{} = old, %__MODULE__{} = fresh) do
    keep_draft? = old.editable and fresh.editable and old.lines != old.seeded_lines
    keep_text? = keep_draft? or fresh.lines == old.lines

    state =
      if keep_text? do
        %{
          fresh
          | lines: old.lines,
            cursor: old.cursor,
            selection: old.selection,
            undo_stack: old.undo_stack,
            redo_stack: old.redo_stack,
            undo_group: old.undo_group
        }
      else
        fresh
      end

    # A field the host makes editable with an `initial_selection` starts that
    # edit selected, as a field started editable does: a card whose
    # placeholder title asks for it each time it enters editing (Merlinex
    # M-665 item 27, F-633) otherwise kept the caret of the edit before.
    state =
      if not old.editable and fresh.editable and fresh.selection != nil,
        do: %{state | cursor: fresh.cursor, selection: fresh.selection},
        else: state

    focused = if fresh.focused == old.seeded_focused, do: old.focused, else: fresh.focused

    %{
      state
      | scroll: old.scroll,
        cursor_timer: old.cursor_timer,
        cursor_visible: old.cursor_visible,
        focused: focused,
        focus_time: if(old.focused and focused, do: old.focus_time, else: fresh.focus_time)
    }
  end

  @doc """
  A one-line field whose host gave it a new text shows the caret the host
  put in it (Merlinex M-702, F-583.1): a search box set to a long `tag:…`
  with the caret at its end kept the old scroll and showed the query's
  start, cut, never the end where the caret is. Called on the update's
  state after its relayout (`old` is the state before the update): the
  relayout clamps the scroll to the old text's width. A text the field kept
  (a draft, or the same text) keeps its scroll, and a multi-line field (a
  card's body) keeps its own.
  """
  def caret_into_view_on_host_text(%__MODULE__{lines: lines}, %__MODULE__{lines: lines} = new), do: new

  def caret_into_view_on_host_text(%__MODULE__{}, %__MODULE__{mode: :single_line} = new),
    do: ensure_cursor_visible(new)

  def caret_into_view_on_host_text(%__MODULE__{}, new), do: new

  @doc """
  This field now owns the keyboard.

  Clears `overlay_open` as well as setting `focused`: being told to focus means
  any "an overlay owns the keyboard" gate is by definition stale. Without that,
  a single missed clear latches the gate and the editor silently ignores
  everything typed into it.
  """
  def focus(%__MODULE__{} = state) do
    %{state | focused: true, overlay_open: false}
    |> forget_held_modifiers()
  end

  @doc """
  This field no longer owns the keyboard.
  """
  def blur(%__MODULE__{} = state) do
    %{state | focused: false}
    |> forget_held_modifiers()
  end

  @doc """
  An overlay owns the keyboard (or has given it back).
  """
  def set_overlay_open(%__MODULE__{} = state, open?) do
    %{state | overlay_open: open? || false}
    |> forget_held_modifiers()
  end

  @doc """
  Forget any modifier key we watched go down but will never watch come up.

  A wheel event carries no modifiers, so Shift+scroll can only work by
  remembering that Shift is down — which makes the key RELEASE load-bearing.
  Every transition above is a moment when key input stops reaching this
  component: focus and blur hand the keyboard to someone else, and the overlay
  gate drops `{:key, _}` outright. A modifier that was down at that moment
  never delivers its release here, and a latched Shift silently turns every
  later scroll into a horizontal one.

  `Ctrl+Shift+F` is the case that found this: the press arrives, the search
  overlay opens and gates key input, the release is dropped, and the buffer
  scrolls sideways from then on.
  """
  def forget_held_modifiers(%__MODULE__{scroll: %Widgex.Scroll.ScrollState{} = scroll} = state) do
    %{state | scroll: Widgex.Scroll.ScrollReducer.set_shift_held(scroll, false)}
  end

  def forget_held_modifiers(%__MODULE__{} = state), do: state

  # ===== QUERY FUNCTIONS (PURE) =====

  @doc """
  Check if point is inside TextField bounds.
  Coordinates are in component-local space (Scenic transforms them).
  """
  def point_inside?(%__MODULE__{frame: frame}, {x, y}) do
    # When component is added with translate, Scenic transforms input coords to local space
    # So we check against (0,0) origin, not frame.pin
    x >= 0 and x <= frame.size.width and
      y >= 0 and y <= frame.size.height
  end

  @doc """
  Get full text as single string with newlines.
  """
  def get_text(%__MODULE__{lines: lines}) do
    Enum.join(lines, "\n")
  end

  @doc """
  Get cursor position as {line, col} tuple (1-indexed).
  """
  def get_cursor(%__MODULE__{cursor: cursor}), do: cursor

  @doc """
  Get line at index (1-indexed). Returns empty string if out of bounds.
  """
  def get_line(%__MODULE__{lines: lines}, line_num) do
    Enum.at(lines, line_num - 1, "")
  end

  @doc """
  Count total lines in the text.
  """
  def line_count(%__MODULE__{lines: lines}), do: length(lines)

  @doc """
  Get the X offset where text starts (accounting for line numbers).
  """
  def text_x_offset(%__MODULE__{show_line_numbers: false}), do: 10

  def text_x_offset(%__MODULE__{show_line_numbers: true, line_number_width: width}),
    do: width + 10

  @doc """
  Calculate the required gutter width for the current number of lines.
  Returns width in pixels that fits the largest line number plus padding.
  """
  def calculate_gutter_width(%__MODULE__{show_line_numbers: false}), do: 0

  def calculate_gutter_width(%__MODULE__{show_line_numbers: true, lines: lines} = state) do
    line_count = length(lines)
    digit_count = if line_count == 0, do: 1, else: trunc(:math.log10(max(1, line_count))) + 1
    # Minimum 2 digits, plus padding on each side
    digits_to_show = max(2, digit_count)
    digit_width = char_width(state, "0")
    # Width = digits + padding (10px on left, 10px on right)
    trunc(digits_to_show * digit_width) + 20
  end

  @doc """
  Update the gutter width if needed based on line count.
  Returns updated state if width changed, original state otherwise.
  """
  def maybe_update_gutter_width(%__MODULE__{show_line_numbers: false} = state), do: state

  def maybe_update_gutter_width(%__MODULE__{show_line_numbers: true} = state) do
    required_width = calculate_gutter_width(state)

    if required_width != state.line_number_width do
      %{state | line_number_width: required_width}
    else
      state
    end
  end

  @doc """
  Calculate character width using FontMetrics.
  Raises if FontMetrics are not available - cursor positioning requires accurate metrics.
  """
  def char_width(%__MODULE__{font: %{metrics: %FontMetrics{} = metrics, size: size}}, char \\ "W") do
    FontMetrics.width(char, size, metrics)
  end

  def char_width(%__MODULE__{font: %{name: name}}, _char) do
    raise "FontMetrics not available for font #{inspect(name)}. TextField requires font metrics for accurate cursor positioning. Ensure the font has a corresponding .metrics file."
  end

  @doc """
  Whether the field draws its line cut with "…" from the start (`ellipsis:`):
  a single-line field asked for it, while it is not focused.
  """
  def cut?(%__MODULE__{mode: :single_line, ellipsis: true, focused: false}), do: true
  def cut?(%__MODULE__{}), do: false

  @doc """
  A cut field (`cut?/1`) draws its line from the start whatever the editor
  last scrolled to, so a press on it is mapped from there: the sideways
  scroll goes back to 0 before the press picks a column. Otherwise the press
  lands by the old scroll, on a word the user can't see (Merlinex M-489,
  F-394). Any other field is returned as it is.
  """
  def drawn_scroll(%__MODULE__{scroll: %{offset_x: x}} = state) when x != 0,
    do: if(cut?(state), do: put_offset_x(state, 0), else: state)

  def drawn_scroll(%__MODULE__{} = state), do: state

  @doc """
  `text` as it fits in `room` pixels: whole when it fits, otherwise the
  longest start of it that fits with "…" after it. Whitespace where the cut
  falls is dropped, so the ellipsis follows the last word ("sigma…").
  """
  def fit_with_ellipsis(%__MODULE__{} = state, text, room) do
    if string_width(state, text) <= room do
      text
    else
      room = room - string_width(state, "…")

      text
      |> String.graphemes()
      |> Enum.reduce_while("", fn g, acc ->
        next = acc <> g
        if string_width(state, next) <= room, do: {:cont, next}, else: {:halt, acc}
      end)
      |> String.trim_trailing()
      |> Kernel.<>("…")
    end
  end

  @doc """
  Calculate the width of a string using FontMetrics if available.
  Handles tab characters by expanding them based on tab_width.
  """
  def string_width(%__MODULE__{} = state, string) do
    # First expand tabs, then measure
    expanded = expand_tabs(state, string)
    string_width_raw(state, expanded)
  end

  # Raw string width without tab expansion (for internal use after tabs are expanded)
  defp string_width_raw(
         %__MODULE__{font: %{metrics: %FontMetrics{} = metrics, size: size}},
         string
       ) do
    FontMetrics.width(string, size, metrics)
  end

  defp string_width_raw(%__MODULE__{font: %{name: name}}, _string) do
    raise "FontMetrics not available for font #{inspect(name)}. TextField requires font metrics for accurate cursor positioning. Ensure the font has a corresponding .metrics file."
  end

  @doc """
  Expand tab characters to spaces based on tab_width setting.
  Uses proper tab stops (columns that are multiples of tab_width).
  """
  def expand_tabs(%__MODULE__{tab_width: tab_width}, string)
      when is_integer(tab_width) and tab_width > 0 do
    expand_tabs_at_column(string, 0, tab_width, [])
  end

  # Fallback if tab_width is nil or invalid - use default of 4
  def expand_tabs(%__MODULE__{}, string) do
    expand_tabs_at_column(string, 0, 4, [])
  end

  defp expand_tabs_at_column("", _col, _tab_width, acc) do
    acc |> Enum.reverse() |> IO.iodata_to_binary()
  end

  defp expand_tabs_at_column(<<"\t", rest::binary>>, col, tab_width, acc) do
    # Calculate spaces to next tab stop
    spaces_needed = tab_width - rem(col, tab_width)
    # Use regular spaces - the renderer will handle positioning
    spaces = String.duplicate(" ", spaces_needed)
    expand_tabs_at_column(rest, col + spaces_needed, tab_width, [spaces | acc])
  end

  defp expand_tabs_at_column(<<char::utf8, rest::binary>>, col, tab_width, acc) do
    expand_tabs_at_column(rest, col + 1, tab_width, [<<char::utf8>> | acc])
  end

  @doc """
  Expand tabs and return {leading_space_count, content} tuple.
  This is used by the renderer to position text with explicit x-offset
  since Scenic renders leading spaces as zero-width.
  """
  def expand_tabs_with_indent(%__MODULE__{} = state, string) do
    expanded = expand_tabs(state, string)
    # Count leading spaces and split
    {leading, content} = split_leading_spaces(expanded)
    indent_width = String.length(leading) * char_width(state)
    {indent_width, content}
  end

  defp split_leading_spaces(string) do
    case Regex.run(~r/^(\s*)(.*)$/s, string) do
      [_, leading, content] -> {leading, content}
      _ -> {"", string}
    end
  end

  @doc """
  Calculate line height from font size and metrics.
  """
  @doc """
  Whether a field that reports its caret (`report_caret: true`) tells its
  host where the caret row now is, going from `old` to `new`: only while
  focused, and when it takes focus, the caret moves, the text changes, or
  the frame's width changes (the text wraps again, so the rows the host
  sized the field to no longer hold: Merlinex M-606, F-502, a card left
  short by a window resize until the next caret move). The field's own
  scroll alone reports nothing.
  """
  def report_caret?(%__MODULE__{} = old, %__MODULE__{report_caret: true, focused: true} = new) do
    not old.focused or old.cursor != new.cursor or old.lines != new.lines or
      old.frame.size.width != new.frame.size.width
  end

  def report_caret?(%__MODULE__{}, %__MODULE__{}), do: false

  @doc """
  Whether a field that reports its caret (`report_caret: true`) but is not
  focused tells its host how tall its rows now are, going from `old` to
  `new`: only when the frame's width changes (the text wraps again). A
  host that sized the field to its rows is then laid out for the new wrap
  whichever field has focus (Merlinex M-611, F-507: a card's body left 4 px
  short by a window resize while its title had focus). It is not a caret
  report: a host must not scroll to the caret of a field nobody is in.
  """
  def report_rows?(%__MODULE__{} = old, %__MODULE__{report_caret: true, focused: false} = new) do
    old.frame.size.width != new.frame.size.width
  end

  def report_rows?(%__MODULE__{}, %__MODULE__{}), do: false

  @doc """
  Whether a field that reports its caret (`report_caret: true`) tells its
  host how tall its rows are as it mounts, focused or not: a host that sizes
  the field to its rows then lays it out by the field's own wrap and line
  pitch from the start, not by its own guess until the first key (Merlinex
  M-639, F-533: a card's wrapped body came up from E half a row short). It is
  a rows report, not a caret report: the host does not scroll to it.
  """
  def report_rows_on_mount?(%__MODULE__{report_caret: report_caret}), do: report_caret

  @doc """
  Where the caret's row is drawn, from the top of the field's frame:
  `%{y: top, height: line_height, content_height: all_rows}`. Follows word
  wrap and the field's own scroll, so a host can scroll its own view to keep the caret in sight.
  """
  def caret_row(%__MODULE__{} = state) do
    {display_line, _col} = ScenicWidgets.TextField.Renderer.caret_display_cursor(state)
    height = line_height(state)
    rows = ScenicWidgets.TextField.Renderer.display_row_count(state)

    # `content_height`: every drawn row (wrapped rows counted) with the 4 px
    # pad above and below, so a host can size the field to its text
    # (Merlinex's card growing with a body being typed, M-60). Below the last
    # row it is at least the half line `ensure_cursor_visible/1` keeps under
    # the caret's row, or a field sized to this report scrolls inside itself
    # when its rows are taller than 16 px (a `line_height:` of 22, M-168).
    %{
      y: (display_line - 1) * height + 4 - state.scroll.offset_y,
      height: height,
      content_height: rows * height + max(8, div(height, 2))
    }
  end

  @doc """
  The gap between a multi-line field's left edge (after any line-number
  gutter) and its text: where row 1's first character is drawn and where a
  click is read from. A host that draws the same text read-only beside the
  field (Merlinex's card in view mode) starts its rows here too.
  """
  def text_padding, do: 10

  @doc """
  The width a wrapping field breaks its rows at, for a text area
  `content_width` wide (the frame less any line-number gutter): the text
  padding on both sides (20), the scrollbar (12) and a buffer (8). The
  renderer, `new/1`'s row count and the caret's row use this one rule, so
  a host that wraps the same text at `wrap_width/1` with the field's font
  breaks its rows at the same characters.
  """
  def wrap_width(content_width), do: content_width - 40

  # The `:line_height` option (pixels between baselines) when the host gave
  # one; otherwise the font size, as before the option existed. `new/1` only
  # ever stores a positive integer; a state built by hand (`%State{}`) has no
  # line height (nil) and takes the font size.
  def line_height(%__MODULE__{line_height: line_height}) when is_integer(line_height),
    do: line_height

  def line_height(%__MODULE__{line_height: nil, font: %{size: size}}), do: size

  @doc """
  Convert a click position (x, y) relative to the component frame to cursor position (line, col).
  Accounts for scroll offset, gutter, and text padding.
  Returns {line, col} tuple (1-indexed).
  """
  @doc """
  Gutter (line-number column) width for a given line count and font.
  Shared by `new/1` and `recalculate_line_number_width/1` so the two can
  never drift apart.
  """
  def gutter_width(false, _lines, _font), do: 0

  def gutter_width(true, lines, font) do
    line_count = length(lines)
    digit_count = if line_count == 0, do: 1, else: trunc(:math.log10(max(1, line_count))) + 1
    digits_to_show = max(2, digit_count)
    digit_width = trunc(font.size * 0.6)
    trunc(digits_to_show * digit_width) + 20
  end

  @doc """
  Recompute the scroll state's VIEWPORT dimensions from the current frame
  and gutter width, preserving the current offsets (clamped).

  Must be called after the frame changes when state is updated in place —
  `new/1` derives these from the content frame, and stale values make the
  visible-region maths wrong (text can vanish while the gutter still draws).
  """
  def recalculate_scroll_viewport(%__MODULE__{scroll: nil} = state), do: state

  def recalculate_scroll_viewport(%__MODULE__{frame: frame, scroll: scroll} = state) do
    content_width = max(frame.size.width - (state.line_number_width || 0), 1)
    content_height = max(frame.size.height, 1)

    scroll =
      scroll
      |> Map.put(:viewport_width, content_width)
      |> Map.put(:viewport_height, content_height)
      |> Widgex.Scroll.ScrollState.clamp()

    %{state | scroll: scroll}
  end

  @doc """
  Recompute the gutter width from current state (line count / font / whether
  line numbers are shown). Used when settings are applied in place.
  """
  def recalculate_line_number_width(%__MODULE__{} = state) do
    %{state | line_number_width: gutter_width(state.show_line_numbers, state.lines, state.font)}
  end

  def click_to_cursor(%__MODULE__{} = state, pos) do
    case click_point(state, pos) do
      {:row, display} -> ScenicWidgets.TextField.Renderer.display_to_source_cursor(state, display)
      {:past_end, cursor} -> cursor
    end
  end

  @doc """
  The `goal_display_col` a press at `pos` leaves: the cursor it lands on
  with the display row and column that were pressed, so the caret is drawn
  on the row the user clicked. At a break with no space (a word wrapped by
  character) one source position is both the end of a row and the start of
  the next; a press at the next row's start is drawn there, as Home draws
  it (Merlinex M-612, F-508; `Renderer.caret_display_cursor/1`). Nil for a
  press below the last row, which goes to the end of the text.
  """
  def click_goal(%__MODULE__{} = state, pos) do
    case click_point(state, pos) do
      {:row, display} ->
        {ScenicWidgets.TextField.Renderer.display_to_source_cursor(state, display), display}

      {:past_end, _cursor} ->
        nil
    end
  end

  # Where a press lands: `{:row, {display_row, display_col}}` on a drawn row,
  # or `{:past_end, cursor}` below the last one.
  defp click_point(%__MODULE__{scroll: scroll} = state, {click_x, click_y}) do
    line_height = line_height(state)
    text_padding = text_padding()
    gutter_width = if state.show_line_numbers, do: state.line_number_width, else: 0

    # Convert click to content coordinates (accounting for scroll and gutter).
    # Input coords arrive already transformed to this component's local space.
    content_x = click_x - gutter_width - text_padding + scroll.offset_x

    # The -4 aligns the click rows with the VISUAL rows: the renderer draws
    # line n's cursor block at (n-1)*line_height + 4 (see render_cursor) and
    # the text baseline at n*line_height, so glyphs sit ~4-6px lower than a
    # naive (n-1)*line_height row model. Without this, clicks in the bottom
    # few pixels of a visual line land one line down (QA A-known-failure #3).
    content_y = click_y + scroll.offset_y - 4

    # Calculate DISPLAY row from Y coordinate
    display_line = max(1, div(max(trunc(content_y), 0), line_height) + 1)
    row_count = ScenicWidgets.TextField.Renderer.display_row_count(state)

    cond do
      # A single-line field has one row however tall its box: a press in the
      # lower half of a box taller than the font is still on that row, and
      # used to read row 2 as "" and land at column 1.
      state.mode == :single_line ->
        {:row, display_point(state, 1, content_x)}

      # Below the last row of a multi-line box (the empty part of a box much
      # taller than its text): the caret goes to the end of the text, as in
      # any text box, so typing appends. It used to land at column 1 of the
      # last row and splice the typing in front of it.
      display_line > row_count ->
        last_line = max(length(state.lines), 1)
        {:past_end, {last_line, String.length(Enum.at(state.lines, last_line - 1, "")) + 1}}

      true ->
        {:row, display_point(state, display_line, content_x)}
    end
  end

  defp display_point(state, display_line, content_x) do
    # X is measured against the row that was actually clicked, which under word
    # wrap is a segment of a source line rather than the whole of it. Measuring
    # against the source line from its first character put every click on the
    # second visual row of a wrapped line at the column it would have had on
    # the first.
    display_text = ScenicWidgets.TextField.Renderer.display_row_text(state, display_line)
    {display_line, x_to_column(state, display_text, content_x)}
  end

  # Convert an X coordinate to a column position within a line of text
  # Uses binary search-like approach for efficiency with FontMetrics
  defp x_to_column(state, line_text, x) when x <= 0, do: 1
  defp x_to_column(state, "", _x), do: 1

  defp x_to_column(state, line_text, x) do
    # Walk through characters and find where the click falls
    chars = String.graphemes(line_text)
    find_column(state, chars, x, 0, 1)
  end

  defp find_column(_state, [], _x, _current_x, col), do: col

  defp find_column(state, [char | rest], x, current_x, col) do
    char_w = string_width(state, char)
    next_x = current_x + char_w

    # Click is within this character - check if closer to left or right edge
    if x < next_x do
      mid = current_x + char_w / 2
      if x < mid, do: col, else: col + 1
    else
      find_column(state, rest, x, next_x, col + 1)
    end
  end

  @doc """
  Get the word at or near the cursor position.
  Returns the word as a string, or nil if cursor is not on a word.
  """
  def word_at_cursor(%__MODULE__{lines: lines, cursor: cursor}), do: word_at(lines, cursor)

  @doc """
  The word at `{line, col}` in `lines`, or nil.

  Takes plain data rather than component state so a host can compute it from
  the document itself (e.g. a buffer store) instead of calling synchronously
  into the live component — which blocks on whatever that component is
  currently rendering.
  """
  def word_at(lines, {line_num, col}) when is_list(lines) do
    line = Enum.at(lines, line_num - 1, "")
    # Convert to 0-indexed
    extract_word_at(line, col - 1)
  end

  @doc """
  Get the word boundaries at a given position.
  Returns {start_col, end_col} (1-indexed, inclusive start, exclusive end for selection).
  Returns nil if position is not on a word.
  """
  def word_boundaries_at(%__MODULE__{lines: lines}, {line_num, col}) do
    line = Enum.at(lines, line_num - 1, "")
    # Convert to 0-indexed internally
    get_word_boundaries(line, col - 1)
  end

  # Get word boundaries at a given 0-indexed position in a string
  # Returns {start_col, end_col} (1-indexed) or nil
  defp get_word_boundaries("", _pos), do: nil

  defp get_word_boundaries(line, pos) do
    graphemes = String.graphemes(line)
    pos = max(0, min(pos, length(graphemes) - 1))

    # Check if position is on a word character
    unless in_word?(graphemes, pos) do
      # Try one position to the left (cursor might be after word)
      if pos > 0 do
        if in_word?(graphemes, pos - 1), do: get_word_boundaries(line, pos - 1), else: nil
      else
        nil
      end
    else
      # Find word boundaries (0-indexed)
      start_pos = find_word_start(graphemes, pos)
      end_pos = find_word_end(graphemes, pos)
      # Convert to 1-indexed, with end_col being position AFTER the word for selection
      {start_pos + 1, end_pos + 2}
    end
  end

  # Extract word at a given 0-indexed position in a string
  defp extract_word_at("", _pos), do: nil

  defp extract_word_at(line, pos) do
    graphemes = String.graphemes(line)
    pos = max(0, min(pos, length(graphemes) - 1))

    # Check if position is on a word character
    unless in_word?(graphemes, pos) do
      # Try one position to the left (cursor might be after word)
      if pos > 0 do
        if in_word?(graphemes, pos - 1), do: extract_word_at(line, pos - 1), else: nil
      else
        nil
      end
    else
      # Find word boundaries
      start_pos = find_word_start(graphemes, pos)
      end_pos = find_word_end(graphemes, pos)
      graphemes |> Enum.slice(start_pos..end_pos) |> Enum.join()
    end
  end

  defp find_word_start(graphemes, pos) when pos <= 0, do: 0

  defp find_word_start(graphemes, pos) do
    if in_word?(graphemes, pos - 1), do: find_word_start(graphemes, pos - 1), else: pos
  end

  defp find_word_end(graphemes, pos) when pos >= length(graphemes) - 1, do: length(graphemes) - 1

  defp find_word_end(graphemes, pos) do
    if in_word?(graphemes, pos + 1), do: find_word_end(graphemes, pos + 1), else: pos
  end

  # Whether the grapheme at 0-indexed `pos` belongs to a word: a word
  # character, or an apostrophe (' or ’) with a word character on both sides,
  # so "don't", "Luke’s" and "l'été" are one word while 'quoted' leaves its
  # quotes out (UAX #29 WB6/WB7; Merlinex M-583).
  defp in_word?(_graphemes, pos) when pos < 0, do: false

  defp in_word?(graphemes, pos) do
    char = Enum.at(graphemes, pos, "")

    word_char?(char) or
      (char in ["'", "’"] and pos > 0 and word_char?(Enum.at(graphemes, pos - 1, "")) and
         word_char?(Enum.at(graphemes, pos + 1, "")))
  end

  # `u`: Unicode word characters, so an accented letter ("Ünïcödé") is part
  # of its word, not a break (Merlinex M-577). Unanchored, so a grapheme
  # whose accent is a combining mark matches on its base letter.
  defp word_char?(char), do: Regex.match?(~r/\w/u, char)

  @doc """
  Get font ascent using FontMetrics if available.
  """
  def font_ascent(%__MODULE__{font: %{metrics: %FontMetrics{} = metrics, size: size}}) do
    FontMetrics.ascent(size, metrics)
  end

  def font_ascent(%__MODULE__{font: %{size: size}}) do
    # Approximation: ~80% of font size
    trunc(size * 0.8)
  end

  @doc """
  Which DISPLAY lines need rendering right now, as `{first, last}` (1-indexed,
  inclusive), given the live scroll offset and frame height.

  Rendering every line of the document builds one primitive per line, which
  on a large file costs seconds and blocks the component. Only lines within
  the viewport (plus `viewport_buffer_lines` either side, so small scrolls
  need no rebuild) are worth drawing — everything else is scissored away.

  Single-line mode always renders its one line.
  """
  def visible_display_range(%__MODULE__{mode: :single_line}, display_count),
    do: {1, display_count}

  def visible_display_range(%__MODULE__{render_window: {first, last}}, display_count) do
    first = min(max(first, 1), max(display_count, 1))
    {first, max(first, min(last, max(display_count, 1)))}
  end

  def visible_display_range(%__MODULE__{} = state, display_count) do
    line_height = line_height(state)
    offset_y = (state.scroll && state.scroll.offset_y) || 0
    height = state.frame.size.height
    buffer = state.viewport_buffer_lines || 5

    last = min(display_count, trunc((offset_y + height) / line_height) + 1 + buffer)

    # Clamp the START to the document as well. If the scroll offset outruns
    # the content (stale content_height, or wrap mode changing the display
    # line count under us), an unclamped start lands past the last line and
    # the range selects NOTHING — the view goes blank exactly when scrolled
    # to the end of the file.
    first =
      max(1, trunc(offset_y / line_height) + 1 - buffer)
      |> min(max(display_count, 1))

    {first, max(last, first)}
  end

  @doc false
  def advance_render_window(%__MODULE__{mode: :single_line} = state), do: state

  def advance_render_window(%__MODULE__{} = state) do
    line_height = line_height(state)
    offset_y = (state.scroll && state.scroll.offset_y) || 0
    buffer = state.viewport_buffer_lines || 96
    viewport_first = max(1, trunc(offset_y / line_height) + 1)
    viewport_last = trunc((offset_y + state.frame.size.height) / line_height) + 1

    case state.render_window do
      {first, last} when viewport_first >= first and viewport_last <= last ->
        state

      _ ->
        %{state | render_window: {max(1, viewport_first - buffer), viewport_last + buffer}}
    end
  end

  @doc false
  def reset_render_window(%__MODULE__{} = state) do
    state
    |> Map.put(:render_window, nil)
    |> advance_render_window()
  end

  @doc """
  Calculate which lines should be rendered based on viewport and scroll position.
  Returns {render_start, render_end} tuple (1-indexed, inclusive).
  """
  def visible_line_range(
        %__MODULE__{
          lines: lines,
          frame: frame,
          vertical_scroll_offset: scroll_y,
          viewport_buffer_lines: buffer_lines
        } = state
      ) do
    line_height = line_height(state)
    viewport_height = frame.size.height
    total_lines = length(lines)

    # Calculate visible range
    visible_start = max(1, div(-scroll_y, line_height) + 1)
    visible_end = min(total_lines, div(-scroll_y + viewport_height, line_height) + 2)

    # Add buffer for smooth scrolling
    render_start = max(1, visible_start - buffer_lines)
    render_end = min(total_lines, visible_end + buffer_lines)

    {render_start, render_end}
  end

  @doc """
  Check if a line number should be rendered based on viewport.
  """
  def should_render_line?(%__MODULE__{} = state, line_num) do
    {render_start, render_end} = visible_line_range(state)
    line_num >= render_start and line_num <= render_end
  end

  @doc """
  Ensure the cursor is visible within the viewport.
  Automatically adjusts scroll offsets if the cursor is outside the visible area.
  Returns updated state with adjusted scroll offsets.
  """
  def ensure_cursor_visible(
        %__MODULE__{
          cursor: {line, col},
          frame: frame,
          scroll: scroll
        } = state
      ) do
    line_height = line_height(state)
    viewport_height = frame.size.height
    viewport_width = frame.size.width

    # Use the cursor's DISPLAY line: with word wrap on it sits further down
    # than its source line, and scrolling by the source line scrolls too
    # little — the bottom of a wrapped document could not be reached.
    {display_line, _display_col} =
      ScenicWidgets.TextField.Renderer.source_to_display_cursor(state, {line, col})

    # Calculate cursor pixel position
    cursor_y = (display_line - 1) * line_height

    # A row's baseline is at its top + one line height, so its descenders and
    # the caret block's last 4 px hang below that. Keep the same half line
    # below the caret's row as `update_scroll_content_size/1` leaves under
    # the last row, or the last row's descenders are cut at the frame's
    # bottom (Merlinex M-488, F-393). A one-line field centres its text and
    # never scrolls down.
    row_bottom_pad = if state.mode == :single_line, do: 0, else: div(line_height, 2)

    # Horizontal position. With wrapping on, every row fits the viewport and
    # the view never scrolls sideways — measuring the SOURCE column here used
    # to shove a wrapped document off-screen to the right whenever the cursor
    # landed on a continuation row (find-next made the text vanish).
    cursor_x =
      if state.wrap_mode == :none do
        current_line = get_line(state, line)
        string_width(state, String.slice(current_line, 0, col - 1))
      else
        0
      end

    # Use the scroll struct's offsets (these are positive values representing content offset)
    scroll_y = scroll.offset_y
    scroll_x = scroll.offset_x

    # Check vertical scrolling
    # scroll.offset_y is how much the content is scrolled DOWN (positive = scrolled down)
    new_scroll_y =
      cond do
        # Cursor is above viewport - scroll up to show it
        cursor_y < scroll_y ->
          cursor_y

        # Cursor is below viewport - scroll down to show it
        cursor_y + line_height + row_bottom_pad > scroll_y + viewport_height ->
          cursor_y + line_height + row_bottom_pad - viewport_height

        # Cursor is visible vertically
        true ->
          scroll_y
      end

    # Check horizontal scrolling
    text_offset = text_x_offset(state)

    new_scroll_x =
      cond do
        # Cursor is left of viewport - scroll left
        cursor_x < scroll_x ->
          cursor_x

        # Cursor is right of viewport - scroll right
        cursor_x + text_offset > scroll_x + viewport_width - 10 ->
          cursor_x + text_offset - viewport_width + 10

        # Cursor is visible horizontally
        true ->
          scroll_x
      end

    # Update both the scroll struct AND legacy fields for backward compatibility
    updated_scroll = %{scroll | offset_x: new_scroll_x, offset_y: new_scroll_y}

    %{
      state
      | scroll: updated_scroll,
        vertical_scroll_offset: -new_scroll_y,
        horizontal_scroll_offset: -new_scroll_x
    }
  end

  @doc """
  After a frame change, re-fit the sideways scroll to the caret when the
  width changed and the caret was in view before it.

  The offset becomes the smallest one that shows the caret: a narrower frame
  scrolls just far enough to keep it at the right edge, and a wider one
  scrolls back towards the line's start (to 0 once the text before the caret
  fits). Carrying the old offset over to a narrower field showed a slice
  from the middle of the text with the caret out of view (TodoMe F-046).

  A caret that was already off-screen (scrolled away from by hand) is left
  where it is, as is everything when only the height changed or the text
  wraps (a wrapped view never scrolls sideways).
  """
  def refit_caret_after_resize(%__MODULE__{} = old, %__MODULE__{} = new) do
    cond do
      new.scroll == nil or old.scroll == nil -> new
      new.wrap_mode != :none -> new
      old.frame.size.width == new.frame.size.width -> new
      not caret_in_view_x?(old) -> new
      true -> put_offset_x(new, max(0, caret_right_x(new) - new.frame.size.width + 10))
    end
  end

  # The caret's x plus the text's inset, as `ensure_cursor_visible/1` keeps it
  # in `[offset_x, offset_x + viewport_width - 10]`.
  defp caret_right_x(%__MODULE__{cursor: {line, col}} = state),
    do:
      string_width(state, String.slice(get_line(state, line), 0, col - 1)) + text_x_offset(state)

  defp caret_in_view_x?(%__MODULE__{scroll: scroll, frame: frame} = state) do
    {line, col} = state.cursor
    x = string_width(state, String.slice(get_line(state, line), 0, col - 1))
    x >= scroll.offset_x and caret_right_x(state) <= scroll.offset_x + frame.size.width - 10
  end

  defp put_offset_x(%__MODULE__{scroll: scroll} = state, offset_x) do
    %{state | scroll: %{scroll | offset_x: offset_x}, horizontal_scroll_offset: -offset_x}
  end

  @doc """
  Like `ensure_cursor_visible/1`, but a cursor that is OFF-screen is brought
  to the vertical middle of the viewport rather than to its nearest edge.
  Used for jumps the user did not steer by hand — landing on a search match —
  where the surrounding lines are the point and an edge-clipped row is not.
  A cursor already on screen leaves the view where it is.
  """
  def reveal_cursor_centered(
        %__MODULE__{cursor: {line, col}, frame: frame, scroll: scroll} = state
      ) do
    line_height = line_height(state)
    viewport_height = frame.size.height

    {display_line, _display_col} =
      ScenicWidgets.TextField.Renderer.source_to_display_cursor(state, {line, col})

    cursor_y = (display_line - 1) * line_height

    on_screen? =
      cursor_y >= scroll.offset_y and cursor_y + line_height <= scroll.offset_y + viewport_height

    if on_screen? do
      ensure_cursor_visible(state)
    else
      max_offset = max(scroll.content_height - viewport_height, 0)
      centered = cursor_y - viewport_height / 2 + line_height / 2
      offset_y = centered |> max(0) |> min(max_offset)

      # Horizontal follow is unchanged: run the normal pass on top.
      ensure_cursor_visible(%{state | scroll: %{scroll | offset_y: offset_y}})
    end
  end

  @doc """
  Scroll the view by a delta amount.
  Positive values scroll down/right, negative values scroll up/left.
  """
  def scroll(
        %__MODULE__{
          vertical_scroll_offset: scroll_y,
          horizontal_scroll_offset: scroll_x
        } = state,
        {delta_x, delta_y}
      ) do
    %{
      state
      | vertical_scroll_offset: scroll_y + delta_y,
        horizontal_scroll_offset: scroll_x + delta_x
    }
  end

  @doc """
  Scroll vertically by a number of lines.
  Positive values scroll down, negative values scroll up.
  """
  def scroll_lines(%__MODULE__{} = state, line_count) do
    line_height = line_height(state)
    delta_y = line_count * line_height
    scroll(state, {0, delta_y})
  end

  @doc """
  Scroll horizontally by a number of characters.
  Positive values scroll right, negative values scroll left.
  """
  def scroll_chars(%__MODULE__{} = state, char_count) do
    char_width = char_width(state)
    delta_x = char_count * char_width
    scroll(state, {delta_x, 0})
  end

  # ===== SCROLLBAR HIT TESTING =====

  @scrollbar_width 10
  @scrollbar_padding 2

  @doc """
  Check if a point is on a scrollbar thumb.
  Returns :x, :y, or nil.
  Coordinates are in component-local space.

  A one-line field draws no scrollbar (`Renderer`'s
  `render_scrollbars_in_content/4`), so nothing on it is a thumb: a press
  over where the thumb would be places the caret (Merlinex M-584).
  """
  def scrollbar_hit_test(%__MODULE__{mode: :single_line}, _point), do: nil

  def scrollbar_hit_test(%__MODULE__{} = state, {x, y}) do
    alias Widgex.Scroll.ScrollState

    scroll = state.scroll
    frame = state.frame
    gutter_offset = if state.show_line_numbers, do: state.line_number_width, else: 0
    content_width = frame.size.width - gutter_offset
    frame_height = frame.size.height

    # Check horizontal scrollbar first (it's at the bottom)
    if ScrollState.scrollable_x?(scroll) do
      h_hit = check_h_scrollbar_hit(state, {x, y}, gutter_offset, content_width, frame_height)

      if h_hit,
        do: h_hit,
        else: check_v_scrollbar_hit(state, {x, y}, gutter_offset, content_width, frame_height)
    else
      check_v_scrollbar_hit(state, {x, y}, gutter_offset, content_width, frame_height)
    end
  end

  defp check_h_scrollbar_hit(state, {x, y}, gutter_offset, content_width, frame_height) do
    alias Widgex.Scroll.ScrollState

    scroll = state.scroll
    track_x = gutter_offset + @scrollbar_padding
    track_y = frame_height - @scrollbar_width - @scrollbar_padding
    track_width = content_width - @scrollbar_padding * 2

    # Account for vertical scrollbar
    track_width =
      if ScrollState.scrollable_y?(scroll) do
        track_width - @scrollbar_width - @scrollbar_padding
      else
        track_width
      end

    {thumb_x_ratio, thumb_width_ratio} = ScrollState.scrollbar_thumb(scroll, :x)
    scale = track_width / scroll.viewport_width
    thumb_width = max(thumb_width_ratio * scale, 20)
    thumb_x = track_x + thumb_x_ratio * scale

    # Check if click is on thumb
    if x >= thumb_x and x <= thumb_x + thumb_width and
         y >= track_y and y <= track_y + @scrollbar_width do
      :x
    else
      nil
    end
  end

  defp check_v_scrollbar_hit(state, {x, y}, gutter_offset, content_width, frame_height) do
    alias Widgex.Scroll.ScrollState

    scroll = state.scroll

    if ScrollState.scrollable_y?(scroll) do
      track_x = gutter_offset + content_width - @scrollbar_width - @scrollbar_padding
      track_y = @scrollbar_padding
      track_height = frame_height - @scrollbar_padding * 2

      # Account for horizontal scrollbar
      track_height =
        if ScrollState.scrollable_x?(scroll) do
          track_height - @scrollbar_width - @scrollbar_padding
        else
          track_height
        end

      {thumb_y_ratio, thumb_height_ratio} = ScrollState.scrollbar_thumb(scroll, :y)
      scale = track_height / scroll.viewport_height
      thumb_height = max(thumb_height_ratio * scale, 20)
      thumb_y = track_y + thumb_y_ratio * scale

      # Check if click is on thumb
      if x >= track_x and x <= track_x + @scrollbar_width and
           y >= thumb_y and y <= thumb_y + thumb_height do
        :y
      else
        nil
      end
    else
      nil
    end
  end

  @doc """
  Get scrollbar track dimensions for drag calculations.
  Returns {track_start, track_length, content_size, viewport_size}.
  """
  def scrollbar_track_info(%__MODULE__{} = state, :x) do
    alias Widgex.Scroll.ScrollState

    scroll = state.scroll
    gutter_offset = if state.show_line_numbers, do: state.line_number_width, else: 0
    content_width = state.frame.size.width - gutter_offset
    track_width = content_width - @scrollbar_padding * 2

    track_width =
      if ScrollState.scrollable_y?(scroll) do
        track_width - @scrollbar_width - @scrollbar_padding
      else
        track_width
      end

    {gutter_offset + @scrollbar_padding, track_width, scroll.content_width, scroll.viewport_width}
  end

  def scrollbar_track_info(%__MODULE__{} = state, :y) do
    alias Widgex.Scroll.ScrollState

    scroll = state.scroll
    frame_height = state.frame.size.height
    track_height = frame_height - @scrollbar_padding * 2

    track_height =
      if ScrollState.scrollable_x?(scroll) do
        track_height - @scrollbar_width - @scrollbar_padding
      else
        track_height
      end

    {@scrollbar_padding, track_height, scroll.content_height, scroll.viewport_height}
  end

  # ===========================================================================
  # Undo/Redo Operations
  # ===========================================================================

  @doc """
  Push current state onto undo stack before making a change.
  Call this BEFORE modifying lines/cursor, not after.
  Clears the redo stack (new changes invalidate redo history).

  A snapshot holds the selection with the text and the caret: an edit that
  keeps a selection (Shift+Tab over selected lines) would otherwise leave its
  selection on the text Ctrl+Z brings back, a range nobody chose, and the
  next key would replace it (Merlinex F-504).
  """
  def push_undo(
        %__MODULE__{
          lines: lines,
          cursor: cursor,
          selection: selection,
          undo_stack: stack,
          undo_max_size: max_size
        } = state
      ) do
    snapshot = {lines, cursor, selection}
    new_stack = [snapshot | stack] |> Enum.take(max_size)
    %{state | undo_stack: new_stack, redo_stack: [], undo_group: nil}
  end

  @doc """
  Push an undo snapshot before a typed character, unless the character
  continues a run of typing: then the run's snapshot already holds the text
  from before it, and one Ctrl+Z takes the whole run back, as in editors.

  A character continues the run when it lands where the run's last character
  left the caret, with nothing selected. Anything else starts a new step: a
  caret move or click (the caret is elsewhere), a selection, a delete, a
  paste, Enter, an undo or redo (each of those goes through push_undo/1 or
  clears the run). typed/2 closes the run after a space or tab, so a step is
  a word and the space after it.

  One snapshot per character kept only the last 100 characters undoable, one
  press each (Merlinex F-303).
  """
  def push_typing_undo(%__MODULE__{} = state), do: push_run_undo(state, :typing)

  @doc """
  Push an undo snapshot before an edit of `kind` (`:typing`, `:backspace` or
  `:delete`), unless the edit continues a run of the same kind: it happens
  where the run's last edit left the caret, with nothing selected. Then the
  run's snapshot already holds the text from before it, and one Ctrl+Z takes
  the whole run back. Any other edit, a caret move, an undo or a redo ends
  the run. The edit records itself with ran/2 (typing with typed/2).

  A held Backspace once took 100 steps for 100 characters, and pushed the
  typing before it out of the history (Merlinex F-323).
  """
  def push_run_undo(
        %__MODULE__{undo_group: {kind, cursor}, cursor: cursor, selection: nil} = state,
        kind
      ),
      do: state

  def push_run_undo(%__MODULE__{} = state, _kind), do: push_undo(state)

  @doc """
  Record that a `:backspace` or `:delete` edit just happened: the next one of
  the same kind at the caret joins its undo step (see push_run_undo/2).
  """
  def ran(%__MODULE__{cursor: cursor} = state, kind) when kind in [:backspace, :delete],
    do: %{state | undo_group: {kind, cursor}}

  @doc """
  Record that `char` was just typed at the caret: the run goes on after it,
  or ends after a space or tab (see push_typing_undo/1).
  """
  def typed(%__MODULE__{} = state, char) when char in [" ", "\t", "\n"],
    do: %{state | undo_group: nil}

  def typed(%__MODULE__{cursor: cursor} = state, _char),
    do: %{state | undo_group: {:typing, cursor}}

  @doc """
  Undo the last change. Returns {:ok, new_state} or {:noop, state} if nothing to undo.
  """
  def undo(%__MODULE__{undo_stack: []} = state), do: {:noop, state}

  def undo(
        %__MODULE__{
          undo_stack: [{prev_lines, prev_cursor, prev_selection} | rest],
          lines: curr_lines,
          cursor: curr_cursor,
          selection: curr_selection,
          redo_stack: redo
        } = state
      ) do
    # Push current state onto redo stack before restoring
    redo_snapshot = {curr_lines, curr_cursor, curr_selection}

    new_state = %{
      state
      | lines: prev_lines,
        cursor: prev_cursor,
        selection: prev_selection,
        undo_stack: rest,
        redo_stack: [redo_snapshot | redo],
        undo_group: nil
    }

    {:ok, ensure_cursor_visible(new_state)}
  end

  @doc """
  Redo the last undone change. Returns {:ok, new_state} or {:noop, state} if nothing to redo.
  """
  def redo(%__MODULE__{redo_stack: []} = state), do: {:noop, state}

  def redo(
        %__MODULE__{
          redo_stack: [{next_lines, next_cursor, next_selection} | rest],
          lines: curr_lines,
          cursor: curr_cursor,
          selection: curr_selection,
          undo_stack: undo
        } = state
      ) do
    # Push current state onto undo stack before restoring
    undo_snapshot = {curr_lines, curr_cursor, curr_selection}

    new_state = %{
      state
      | lines: next_lines,
        cursor: next_cursor,
        selection: next_selection,
        redo_stack: rest,
        undo_stack: [undo_snapshot | undo],
        undo_group: nil
    }

    {:ok, ensure_cursor_visible(new_state)}
  end

  @doc """
  Check if undo is available.
  """
  def can_undo?(%__MODULE__{undo_stack: stack}), do: stack != []

  @doc """
  Check if redo is available.
  """
  def can_redo?(%__MODULE__{redo_stack: stack}), do: stack != []
end
