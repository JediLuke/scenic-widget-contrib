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
    # {line, col} tuple (1-indexed)
    :cursor,
    # Component ID (for events)
    :id,

    # Display
    # Boolean, whether component has focus
    :focused,
    # System.monotonic_time when focus was gained (for debouncing)
    :focus_time,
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
    # %{text:, background:, cursor:, line_numbers:, border:, focused_border:}
    :colors,
    # Which edges get the 1px border line (default all four)
    :border_sides,
    # Host says an overlay (menu/dialog) owns the pointer — ignore clicks
    :overlay_open,

    # Rectangles of the field, %{x:, y:, width:, height:}, over which the host has
    # drawn something small of its own: a press there is not this field's.
    :covers,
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
    # Keeps focus, the caret, selection, copy and find, and refuses edits.
    # Not `editable: false`, which gives up the keyboard altogether.
    :read_only,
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
    # {layout_key, %{line_text => width}} from the last content-size pass, so
    # an edit measures the lines it touched and looks the rest up.
    :width_memo,
    # {lines, text}: the document joined for the hidden semantic primitive,
    # kept until the lines change (joining 100,000 lines takes ~50 ms).
    :semantic_text,
    # The display column a run of vertical moves is aiming at.
    #
    # It cannot be re-derived from the cursor on each move: stepping through a
    # short row would clip it, and the column would ratchet leftward instead of
    # coming back on the next long row. Set by the first Up/Down of a run and
    # cleared by anything that moves the cursor horizontally or edits.
    :goal_display_col,
    # Store-backed: a caret motion was forwarded to the store, so its answer
    # must show the caret even if the caret did not move (Ctrl+End at the end
    # after a wheel scroll). Set on forward, consumed by the next snapshot.
    :reveal_caret_on_next_snapshot,
    # Store-backed: absolute Up/Down targets sent to the store and not yet
    # answered by a snapshot, oldest first (QA B-184).
    :display_moves_in_flight,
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
    # The pointer's last position during a text drag, and whether an
    # autoscroll tick is pending: a drag held still past the view's edge
    # keeps scrolling (QA B-115).
    :drag_pointer,
    :drag_autoscroll,

    # Double-click detection
    # System.monotonic_time(:millisecond) of last click
    :last_click_time,
    # {line, col} of last click for double-click detection
    :last_click_pos,
    # Clicks in a row on last_click_pos: 1, then 2 (word), then 3 (line).
    # Set whenever last_click_time is set to a time.
    :last_click_count,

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

    # Row decorations (see ScenicWidgets.TextField.Decorations): the source
    # that publishes them, the set on show (shifted through every edit), and
    # how each kind is drawn: %{kind => %{bg: color, strong: color}}, plus
    # :filler_bg and :mark, each a colour.
    #
    # `late_decorations` is the last payload refused for not describing the
    # text shown. It and the text come from different sources, so it may have
    # arrived first: it is tried again whenever the text changes.
    :decoration_source,
    :decorations,
    :late_decorations,
    :decoration_styles,

    # The column left of the line numbers (ScenicWidgets.TextField.Annotations),
    # sourced, shifted and kept back as decorations are. `annotation_styles` has
    # its colours. `annotation_hover` is the key the pointer is on, and
    # `annotation_tip` the line it rested on: nil until it has.
    :annotation_source,
    :annotations,
    :late_annotations,
    :annotation_styles,
    :annotation_hover,
    :annotation_tip,

    # Buttons over marked runs of rows (ScenicWidgets.TextField.RowButtons): what is
    # marked, how they look, and `{action, key}` of the one the pointer is on.
    :button_source,
    :buttons,
    :button_styles,
    :button_hover,

    # Linked scrolling. With `scroll_link` the field tells its parent about
    # every scroll the user causes. `linked_scroll` is where the last
    # {:scroll_to, _} asked to be, before clamping (nil: never asked): the
    # other field may be longer or wider than this one is, or is yet.
    :scroll_link,
    :linked_scroll,

    # What belongs at the top of the view: {{line, col} | :start, pixels past
    # its row, the offset_y it was left at}, or nil. See Reducer.keep_top_line/2.
    :top_anchor,

    # False opens every fold and refuses new ones. `kept_folds` then holds the
    # document's own (nil while folding is on), for when it is turned back on.
    :folding,
    :kept_folds,

    # {key, mods} pairs the host acts on itself: they are not this field's.
    :host_keys,

    # A document came back with its stored view and nothing has been done to
    # it since: decorations that arrive now leave its top line at the top.
    :restored_view,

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
    :undo_max_size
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
    scroll_direction = scroll_direction(wrap_mode)

    # Calculate initial content size
    # For wrapped modes, content_height depends on display line count, not source line count
    content_width = calculate_content_width(lines, font, content_frame, wrap_mode)
    content_height = calculate_content_height(lines, font, content_frame, wrap_mode)

    viewport_buffer_lines = Map.get(data, :viewport_buffer_lines, 96)
    max_visible_lines = calculate_max_lines(frame, font)

    %__MODULE__{
      frame: frame,
      lines: lines,
      cursor: Map.get(data, :initial_cursor, {1, 1}),
      id: Map.get(data, :id),

      # Display
      focused: Map.get(data, :focused, false),
      focus_time:
        if(Map.get(data, :focused, false), do: System.monotonic_time(:millisecond), else: nil),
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
      colors: Map.get(data, :colors) || default_colors(),
      # A one-line field embedded in a pane has no room for a caption beside
      # it, so it says what it is for itself.
      placeholder: Map.get(data, :placeholder),
      border_sides: Map.get(data, :border_sides, [:top, :right, :bottom, :left]),
      overlay_open: Map.get(data, :overlay_open, false),
      covers: Map.get(data, :covers, []),
      gutter_menu: nil,
      gutter_menu_theme: Map.get(data, :gutter_menu_theme),
      fold_level: Map.get(data, :fold_level, 1),

      # Buffer-backed mode
      dispatch: Map.get(data, :dispatch),
      source: Map.get(data, :source),
      buffer_id: Map.get(data, :buffer_id),

      # Interaction
      editable: Map.get(data, :editable, true),
      read_only: Map.get(data, :read_only, false),
      selectable: Map.get(data, :selectable, true),

      # Text Wrapping & Scrolling
      auto_indent: Map.get(data, :auto_indent, true),
      wrap_mode: wrap_mode,
      scroll:
        init_scroll(content_frame,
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
      width_memo: nil,
      semantic_text: nil,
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
      # `initial_selection: {anchor, head}` (positions `{line, col}`) selects
      # a range instead: a Save As name with its stem selected and the
      # extension kept. Pass `initial_cursor` at the head to match.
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

      # Row decorations
      decoration_source: Map.get(data, :decoration_source),
      decorations: nil,
      late_decorations: nil,
      decoration_styles: Map.get(data, :decoration_styles, %{}),

      # Annotations
      annotation_source: Map.get(data, :annotation_source),
      annotations: nil,
      late_annotations: nil,
      annotation_styles: Map.get(data, :annotation_styles, %{}),
      annotation_hover: nil,
      annotation_tip: nil,

      # Buttons over runs of rows
      button_source: Map.get(data, :button_source),
      buttons: nil,
      button_styles: Map.get(data, :button_styles),
      button_hover: nil,

      # Linked scrolling
      scroll_link: Map.get(data, :scroll_link, false),
      linked_scroll: nil,
      top_anchor: nil,
      folding: true,
      kept_folds: nil,
      host_keys: Map.get(data, :host_keys, []),
      restored_view: false,

      # Search state
      search_query: nil,
      search_matches: [],
      search_current_index: 0,

      # Undo/Redo state
      undo_stack: [],
      redo_stack: [],
      undo_max_size: Map.get(data, :undo_max_size, 100)
    }
    # If first_visible_line is provided, adjust scroll to show that line at the top
    |> maybe_restore_scroll_position(data, content_frame)
    |> put_folding(Map.get(data, :folding, true))
  end

  @doc """
  Turn folding on or off. Off, everything is open; the folds there were are
  kept, and come back with it, except those that would hide the caret.
  """
  def put_folding(%__MODULE__{folding: same} = state, same), do: state

  def put_folding(%__MODULE__{} = state, false) do
    %{
      state
      | folding: false,
        kept_folds: state.folds,
        folds: MapSet.new(),
        fold_hover_line: nil,
        gutter_menu: nil
    }
  end

  def put_folding(%__MODULE__{cursor: {line, _col}, kept_folds: kept} = state, true) do
    folds = ScenicWidgets.TextField.Folding.expand_to_line(state.lines, kept, line)
    %{state | folding: true, kept_folds: nil, folds: folds}
  end

  @doc "The document's folds, open for the moment or not."
  def own_folds(%__MODULE__{folding: true, folds: folds}), do: folds || MapSet.new()
  def own_folds(%__MODULE__{folding: false, kept_folds: folds}), do: folds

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
    line_height = state.font.size

    case state.wrap_mode do
      :none ->
        # Simple: each source line is one display line
        (target_line - 1) * line_height

      _wrap ->
        # Wrapped: need to count display lines for all source lines before target
        max_width = content_frame.size.width - 40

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

  defp calculate_content_height(lines, font, frame, wrap_mode) do
    line_height = font.size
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
          max_width = frame.size.width - 40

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

  defp initial_selection(%{initial_selection: {{_, _} = anchor, {_, _} = head}}, _lines),
    do: {anchor, head}

  defp initial_selection(_data, _lines), do: nil

  defp parse_initial_text(%{initial_text: text} = data) when is_bitstring(text) do
    text_lines(Map.get(data, :mode, :multi_line), text)
  end

  defp parse_initial_text(_) do
    # Default to empty
    [""]
  end

  @doc """
  The field's lines for `text`. A one-line field keeps a newline as a
  character of its one line (a file name may hold one, QA B-344): split, the
  name became two lines drawn on top of each other, and editing it reached
  only the first. `expand_tabs/2` draws such a newline as `␊`.
  """
  def text_lines(:single_line, text), do: [text]
  def text_lines(_mode, text), do: String.split(text, "\n")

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

  # Greys that read over a dark or a light page: a host that wants its kinds
  # told apart says how through `decoration_styles`.
  @default_decoration_style %{bg: {128, 128, 128, 45}, strong: {128, 128, 128, 100}}
  @default_decoration_colors %{
    filler_bg: {128, 128, 128, 25},
    mark: {128, 128, 128},
    collapsed_bg: {128, 128, 128, 45},
    collapsed_text: {128, 128, 128}
  }

  @doc "How a decoration kind is drawn: `%{bg: color, strong: color}`."
  def decoration_style(%__MODULE__{decoration_styles: styles}, kind) when is_atom(kind) do
    case styles do
      %{^kind => style} -> Map.merge(@default_decoration_style, style)
      _ -> @default_decoration_style
    end
  end

  @doc """
  The colour of filler rows (`:filler_bg`), of gutter marks (`:mark`), or of a
  collapsed row (`:collapsed_bg`) and what it says (`:collapsed_text`).
  """
  def decoration_color(%__MODULE__{decoration_styles: styles}, key)
      when key in [:filler_bg, :mark, :collapsed_bg, :collapsed_text],
      do: styles |> Map.take([key]) |> Enum.into(@default_decoration_colors) |> Map.fetch!(key)

  # Greys again, and a tip that is a panel over either page.
  @default_annotation_colors %{
    text: {128, 128, 128},
    strong: {150, 150, 150},
    dim: {110, 110, 110},
    rule: {128, 128, 128, 70},
    hover_bg: {128, 128, 128, 45},
    tip_bg: {40, 40, 44},
    tip_border: {110, 110, 116},
    tip_text: {230, 230, 230},
    tip_dim: {170, 170, 176}
  }

  @doc "A colour of the annotation column: one of `annotation_styles`, or a grey."
  def annotation_color(%__MODULE__{annotation_styles: styles}, key),
    do: @default_annotation_colors |> Map.merge(styles) |> Map.fetch!(key)

  defp calculate_max_lines(frame, font) do
    line_height = font.size
    trunc(frame.size.height / line_height)
  end

  # ===== KEYBOARD OWNERSHIP TRANSITIONS (PURE) =====
  #
  # Public so unit tests can pin them directly; the component's handle_put/2
  # clauses are thin wrappers that also touch Scenic (capture/release input,
  # push the graph).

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

  @doc """
  Whether Shift is down, from a key that is not this field's to act on. Any key
  tells: a release that went to a dialog is made good by the next key there is.
  """
  def hear_shift(%__MODULE__{} = state, {key, action, _mods})
      when key in [:key_leftshift, :key_rightshift],
      do: put_shift(state, action != 0)

  def hear_shift(%__MODULE__{} = state, {_key, _action, mods}),
    do: put_shift(state, :shift in mods)

  defp put_shift(%__MODULE__{scroll: %Widgex.Scroll.ScrollState{} = scroll} = state, held?),
    do: %{state | scroll: Widgex.Scroll.ScrollReducer.set_shift_held(scroll, held?)}

  # Not every field scrolls.
  defp put_shift(%__MODULE__{scroll: nil} = state, _held?), do: state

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
  The gutter's width in pixels for the text and decorations on show: the line
  number column (`gutter_width/3`), left of it the annotations, and right of it
  the mark column.
  """
  def calculate_gutter_width(%__MODULE__{} = state),
    do:
      annotation_width(state) +
        gutter_width(state.show_line_numbers, state.lines, state.font) + mark_column_width(state)

  @annotation_padding 8

  @doc "The width of the annotation column: none without annotations or line numbers."
  def annotation_width(%__MODULE__{annotations: nil}), do: 0
  def annotation_width(%__MODULE__{show_line_numbers: false}), do: 0

  def annotation_width(%__MODULE__{annotations: %{columns: columns}} = state),
    do: ceil(columns * annotation_char_width(state)) + 2 * @annotation_padding

  def annotation_padding, do: @annotation_padding

  @doc "Notes are smaller than the text: they are read one at a time."
  def annotation_font_size(%__MODULE__{font: %{size: size}}), do: max(round(size * 0.62), 9)

  @doc "How wide a character of a note is."
  def annotation_char_width(%__MODULE__{font: %{size: size}} = state),
    do: char_width(state) * annotation_font_size(state) / size

  @doc """
  The gutter column that decoration marks are drawn in. It exists only while
  decorations are present, even ones that hold no mark, so that it does not
  come and go with the first mark. It sits right of the line numbers: they
  stay where they are when it appears, and the text moves over by its width.
  """
  def mark_column_width(%__MODULE__{decorations: nil}), do: 0
  def mark_column_width(%__MODULE__{show_line_numbers: false}), do: 0
  def mark_column_width(%__MODULE__{font: %{size: size}}), do: trunc(size * 0.6) + 6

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

  # Only a one-line field holds a newline inside a line (`text_lines/2`).
  # Drawn raw it breaks the line, and measured raw FontMetrics treats it as a
  # line break, so it is drawn and measured as its Control Picture: one
  # grapheme for one, keeping the caret and selection on the drawn text.
  defp expand_tabs_at_column(<<"\n", rest::binary>>, col, tab_width, acc) do
    expand_tabs_at_column(rest, col + 1, tab_width, ["␊" | acc])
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
  def line_height(%__MODULE__{font: %{size: size}}) do
    # Use font size as line height
    # Could be enhanced with FontMetrics.ascent + descent if needed
    size
  end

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
  Unwrapped text scrolls sideways, wrapped text does not: `new/1` sets the
  scroll's direction so, and so must a wrap mode changed in place. Without it
  the wheel and the scrollbar stayed dead sideways after wrap was turned off.
  """
  def match_scroll_direction_to_wrap(%__MODULE__{} = state),
    do: %{state | scroll: %{state.scroll | direction: scroll_direction(state.wrap_mode)}}

  defp scroll_direction(:none), do: :both
  defp scroll_direction(_wrap), do: :vertical

  @doc """
  Recompute the gutter width from current state (line count / font / whether
  line numbers are shown). Used when settings are applied in place.
  """
  def recalculate_line_number_width(%__MODULE__{} = state) do
    %{state | line_number_width: calculate_gutter_width(state)}
  end

  def click_to_cursor(%__MODULE__{scroll: scroll} = state, {click_x, click_y}) do
    line_height = line_height(state)
    # Same as in renderer
    text_padding = 10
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

    # Calculate DISPLAY row from Y coordinate. A click below the text is a click
    # on the last row: clamp BEFORE measuring X, or X is measured against the
    # empty row under the text and every such click lands in column 1.
    # A click on a filler row, which has no text, is one on the nearest row
    # that has.
    display_line =
      (div(max(trunc(content_y), 0), line_height) + 1)
      |> max(1)
      |> min(ScenicWidgets.TextField.Renderer.display_row_count(state))
      |> then(&ScenicWidgets.TextField.Renderer.nearest_text_row(state, &1))

    # X is measured against the row that was actually clicked, which under word
    # wrap is a segment of a source line rather than the whole of it. Measuring
    # against the source line from its first character put every click on the
    # second visual row of a wrapped line at the column it would have had on
    # the first.
    display_text = ScenicWidgets.TextField.Renderer.display_row_text(state, display_line)

    display_col =
      state
      |> x_to_column(display_text, content_x)
      |> hanging_column(state, display_text, display_line, content_x)

    ScenicWidgets.TextField.Renderer.display_to_source_cursor(
      state,
      {display_line, display_col}
    )
  end

  # A click past a row's text may land among the spaces word wrap swallowed at
  # its break, drawn hanging off the row's end: it lands on the nearest of
  # them, as on any character (QA B-256, B-259).
  defp hanging_column(col, state, display_text, display_line, content_x) do
    text_width = string_width(state, display_text)
    last_col = ScenicWidgets.TextField.Renderer.display_row_last_col(state, display_line)

    if col == String.length(display_text) + 1 and last_col > col and content_x > text_width do
      min(col + round((content_x - text_width) / string_width(state, " ")), last_col)
    else
      col
    end
  end

  # Convert an X coordinate to a column position within a line of text
  # Uses binary search-like approach for efficiency with FontMetrics
  defp x_to_column(state, line_text, x) when x <= 0, do: 1
  defp x_to_column(state, "", _x), do: 1

  defp x_to_column(state, line_text, x) do
    # Walk through characters and find where the click falls
    chars = String.graphemes(line_text)
    find_column(state, chars, x, 0, 1, 0)
  end

  defp find_column(_state, [], _x, _current_x, col, _cells), do: col

  defp find_column(state, [char | rest], x, current_x, col, cells) do
    {char_w, char_cells} = grapheme_extent(state, char, cells)
    next_x = current_x + char_w

    # Click is within this character - check if closer to left or right edge
    if x < next_x do
      mid = current_x + char_w / 2
      if x < mid, do: col, else: col + 1
    else
      find_column(state, rest, x, next_x, col + 1, cells + char_cells)
    end
  end

  # {width, cells} of one grapheme drawn `cells` cells into its row. A tab
  # reaches only to the next stop, as expand_tabs/2 draws it; measured alone
  # it was always a full tab_width wide, and every tab before a click pushed
  # the caret left of the pointer.
  defp grapheme_extent(state, "\t", cells) do
    pad = String.duplicate(" ", cells)
    tab = String.duplicate(" ", String.length(expand_tabs(state, pad <> "\t")) - cells)
    {string_width(state, tab), String.length(tab)}
  end

  defp grapheme_extent(state, char, _cells),
    do: {string_width(state, char), length(String.to_charlist(char))}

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
    char_at_pos = Enum.at(graphemes, pos, "")

    unless word_char?(char_at_pos) do
      # Try one position to the left (cursor might be after word)
      if pos > 0 do
        char_before = Enum.at(graphemes, pos - 1, "")
        if word_char?(char_before), do: get_word_boundaries(line, pos - 1), else: nil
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
    char_at_pos = Enum.at(graphemes, pos, "")

    unless word_char?(char_at_pos) do
      # Try one position to the left (cursor might be after word)
      if pos > 0 do
        char_before = Enum.at(graphemes, pos - 1, "")
        if word_char?(char_before), do: extract_word_at(line, pos - 1), else: nil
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
    char = Enum.at(graphemes, pos - 1, "")
    if word_char?(char), do: find_word_start(graphemes, pos - 1), else: pos
  end

  defp find_word_end(graphemes, pos) when pos >= length(graphemes) - 1, do: length(graphemes) - 1

  defp find_word_end(graphemes, pos) do
    char = Enum.at(graphemes, pos + 1, "")
    if word_char?(char), do: find_word_end(graphemes, pos + 1), else: pos
  end

  # `u`: Unicode letters are word characters, as Ctrl+arrows treat them
  # (QA B-082: ASCII `\w` made a double-click on `ï` select `na` of `naïve`).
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

    # A row's ink reaches below its line box: the caret starts a few pixels
    # down (Renderer.row_top/2) and descenders hang under the baseline. Follow
    # the cursor down far enough to show the whole row, with the half-line air
    # update_scroll_content_size leaves under the last line, so Ctrl+End lands
    # on the bottom of the scroll range instead of cutting the last line
    # through its descenders (QA B-114). A one-line field centres its row.
    # The horizontal scrollbar covers the frame's foot: clear it too (QA B-307).
    bottom_air =
      if state.mode == :single_line,
        do: 0,
        else: div(line_height, 2) + h_scrollbar_clearance(state)

    # Check vertical scrolling
    # scroll.offset_y is how much the content is scrolled DOWN (positive = scrolled down)
    new_scroll_y =
      cond do
        # Cursor is above viewport - scroll up to show it
        cursor_y < scroll_y ->
          cursor_y

        # Cursor is below viewport - scroll down to show it. A view too short
        # for the row and its air keeps the row's top in view instead.
        cursor_y + line_height + bottom_air > scroll_y + viewport_height ->
          min(cursor_y, cursor_y + line_height + bottom_air - viewport_height)

        # Cursor is visible vertically
        true ->
          scroll_y
      end

    # Check horizontal scrolling
    text_offset = text_x_offset(state)
    right_air = 10 + v_scrollbar_clearance(state)

    new_scroll_x =
      cond do
        # Cursor is left of viewport - scroll left
        cursor_x < scroll_x ->
          cursor_x

        # Cursor is right of viewport - scroll right, clear of the vertical
        # scrollbar drawn over the frame's right edge (QA B-309)
        cursor_x + text_offset > scroll_x + viewport_width - right_air ->
          cursor_x + text_offset - viewport_width + right_air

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
  Whether the cursor's row lies wholly inside the viewport, vertically, in
  the current layout (word wrap and folds included).
  """
  def cursor_on_screen?(%__MODULE__{cursor: {line, col}, frame: frame, scroll: scroll} = state) do
    line_height = line_height(state)

    {display_line, _display_col} =
      ScenicWidgets.TextField.Renderer.source_to_display_cursor(state, {line, col})

    cursor_y = (display_line - 1) * line_height
    cursor_y >= scroll.offset_y and cursor_y + line_height <= scroll.offset_y + frame.size.height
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

    state =
      if on_screen? do
        state
      else
        max_offset = max(scroll.content_height - viewport_height, 0)
        centered = cursor_y - viewport_height / 2 + line_height / 2
        offset_y = centered |> max(0) |> min(max_offset)
        %{state | scroll: %{scroll | offset_y: offset_y}}
      end

    state |> reveal_columns_centered() |> ensure_cursor_visible()
  end

  @doc "The caret's line in the middle of the view, whether or not it was in sight."
  def center_cursor(%__MODULE__{cursor: cursor, scroll: scroll} = state) do
    {row, _col} = ScenicWidgets.TextField.Renderer.source_to_display_cursor(state, cursor)
    middle = (row - 0.5) * line_height(state) - scroll.viewport_height / 2
    scroll = Widgex.Scroll.ScrollState.clamp(%{scroll | offset_y: round(middle)})
    %{state | scroll: scroll} |> reveal_columns_centered() |> ensure_cursor_visible()
  end

  # Sideways, the same rule: a jump that leaves the cursor, or the current
  # match starting at it, outside the visible columns brings it to the middle
  # of the view — not 10 px from the right edge with the match cut off past
  # it (QA B-254). Never scrolls further than the line's own end. It is the
  # whole match that is centred: centring its start cut off one longer than
  # half the view; one wider than the view shows its start.
  defp reveal_columns_centered(%__MODULE__{wrap_mode: :none, cursor: {line, col}} = state) do
    %{scroll: scroll, frame: frame} = state
    text = get_line(state, line)
    cursor_x = string_width(state, String.slice(text, 0, col - 1))
    match_w = current_match_width(state)
    end_x = cursor_x + match_w
    view_w = frame.size.width - text_x_offset(state) - 10

    if cursor_x >= scroll.offset_x and end_x <= scroll.offset_x + view_w do
      state
    else
      line_end = max(string_width(state, text) + 40 - view_w, 0)
      centred = cursor_x - max(view_w - match_w, 0) / 2
      offset_x = centred |> max(0) |> min(line_end)
      %{state | scroll: %{scroll | offset_x: offset_x}}
    end
  end

  defp reveal_columns_centered(state), do: state

  defp current_match_width(
         %__MODULE__{search_matches: [_ | _] = matches, cursor: {line, col}} = state
       ) do
    case Enum.at(matches, state.search_current_index || 0) do
      {^line, ^col, text} -> string_width(state, text)
      _other -> 0
    end
  end

  defp current_match_width(_state), do: 0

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

  # ===== LINKED SCROLLING =====

  @doc "The view where a scroll link asks it to be, as near as the content allows."
  def scroll_to(%__MODULE__{} = state, %{offset_x: x, offset_y: y}),
    do: rest_on_link(%{state | linked_scroll: %{offset_x: x, offset_y: y}})

  @doc "Back to where the link last asked for, now that the content's size has changed."
  def rest_on_link(%__MODULE__{linked_scroll: nil} = state), do: state

  def rest_on_link(%__MODULE__{linked_scroll: linked, scroll: scroll} = state),
    do: %{state | scroll: scroll |> Map.merge(linked) |> Widgex.Scroll.ScrollState.clamp()}

  @doc """
  After this field scrolled itself from `old_scroll`: the axis that moved is
  where it is now, the other stays where the link wants it. A field too narrow
  to follow its peer sideways must not pull the peer back when it is scrolled
  down.
  """
  def leave_link(%__MODULE__{linked_scroll: nil} = state, _old_scroll), do: state

  def leave_link(%__MODULE__{linked_scroll: linked, scroll: scroll} = state, old_scroll) do
    moved =
      for axis <- [:offset_x, :offset_y],
          Map.fetch!(scroll, axis) != Map.fetch!(old_scroll, axis),
          into: %{},
          do: {axis, Map.fetch!(scroll, axis)}

    %{state | linked_scroll: Map.merge(linked, moved)}
  end

  @doc "The offsets a scroll link shares: this field's own, unless the link wants others."
  def link_offsets(%__MODULE__{linked_scroll: nil, scroll: scroll}),
    do: Map.take(scroll, [:offset_x, :offset_y])

  def link_offsets(%__MODULE__{linked_scroll: linked}), do: linked

  # ===== SCROLLBAR HIT TESTING =====

  @scrollbar_width 10
  @scrollbar_padding 2

  @doc """
  Pixels the horizontal scrollbar covers at the bottom of the frame. It is
  drawn over the text whenever a row is wider than the view, so the caret
  row and the last line must stay above it (QA B-307).
  """
  def h_scrollbar_clearance(%__MODULE__{mode: :single_line}), do: 0

  def h_scrollbar_clearance(%__MODULE__{scroll: scroll}) do
    if Widgex.Scroll.ScrollState.scrollable_x?(scroll),
      do: @scrollbar_width + @scrollbar_padding,
      else: 0
  end

  @doc """
  Pixels the vertical scrollbar covers at the frame's right edge while the
  content is taller than the view (QA B-309).
  """
  def v_scrollbar_clearance(%__MODULE__{mode: :single_line}), do: 0

  def v_scrollbar_clearance(%__MODULE__{scroll: scroll}) do
    if Widgex.Scroll.ScrollState.scrollable_y?(scroll),
      do: @scrollbar_width + @scrollbar_padding,
      else: 0
  end

  @doc """
  Check if a point is on a scrollbar thumb.
  Returns :x, :y, or nil.
  Coordinates are in component-local space.
  """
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
  Check if a point is on a scrollbar TRACK, off its thumb (QA B-227).
  Returns `{:x | :y, :before | :after}`, the side of the thumb the point
  is on, or nil. Coordinates are in component-local space.
  """
  def scrollbar_track_hit_test(%__MODULE__{} = state, {x, y}) do
    alias Widgex.Scroll.ScrollState

    scroll = state.scroll
    gutter_offset = if state.show_line_numbers, do: state.line_number_width, else: 0
    content_width = state.frame.size.width - gutter_offset
    frame_height = state.frame.size.height

    h_side =
      if ScrollState.scrollable_x?(scroll) do
        {track_x, track_length, _content, viewport} = scrollbar_track_info(state, :x)
        track_y = frame_height - @scrollbar_width - @scrollbar_padding
        {thumb_x_ratio, thumb_width_ratio} = ScrollState.scrollbar_thumb(scroll, :x)
        scale = track_length / viewport
        thumb_x = track_x + thumb_x_ratio * scale
        thumb_width = max(thumb_width_ratio * scale, 20)

        if y >= track_y and y <= track_y + @scrollbar_width,
          do: track_side(x, track_x, track_length, thumb_x, thumb_width)
      end

    v_side =
      if ScrollState.scrollable_y?(scroll) do
        {track_y, track_length, _content, viewport} = scrollbar_track_info(state, :y)
        track_x = gutter_offset + content_width - @scrollbar_width - @scrollbar_padding
        {thumb_y_ratio, thumb_height_ratio} = ScrollState.scrollbar_thumb(scroll, :y)
        scale = track_length / viewport
        thumb_y = track_y + thumb_y_ratio * scale
        thumb_height = max(thumb_height_ratio * scale, 20)

        if x >= track_x and x <= track_x + @scrollbar_width,
          do: track_side(y, track_y, track_length, thumb_y, thumb_height)
      end

    cond do
      h_side -> {:x, h_side}
      v_side -> {:y, v_side}
      true -> nil
    end
  end

  defp track_side(p, track_start, track_length, thumb_start, thumb_length) do
    cond do
      p < track_start or p > track_start + track_length -> nil
      p < thumb_start -> :before
      p > thumb_start + thumb_length -> :after
      true -> nil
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
  """
  def push_undo(
        %__MODULE__{lines: lines, cursor: cursor, undo_stack: stack, undo_max_size: max_size} =
          state
      ) do
    snapshot = {lines, cursor}
    new_stack = [snapshot | stack] |> Enum.take(max_size)
    %{state | undo_stack: new_stack, redo_stack: []}
  end

  @doc """
  Undo the last change. Returns {:ok, new_state} or {:noop, state} if nothing to undo.
  """
  def undo(%__MODULE__{undo_stack: []} = state), do: {:noop, state}

  def undo(
        %__MODULE__{
          undo_stack: [{prev_lines, prev_cursor} | rest],
          lines: curr_lines,
          cursor: curr_cursor,
          redo_stack: redo
        } = state
      ) do
    # Push current state onto redo stack before restoring
    redo_snapshot = {curr_lines, curr_cursor}

    new_state = %{
      state
      | lines: prev_lines,
        cursor: prev_cursor,
        undo_stack: rest,
        redo_stack: [redo_snapshot | redo]
    }

    {:ok, ensure_cursor_visible(new_state)}
  end

  @doc """
  Redo the last undone change. Returns {:ok, new_state} or {:noop, state} if nothing to redo.
  """
  def redo(%__MODULE__{redo_stack: []} = state), do: {:noop, state}

  def redo(
        %__MODULE__{
          redo_stack: [{next_lines, next_cursor} | rest],
          lines: curr_lines,
          cursor: curr_cursor,
          undo_stack: undo
        } = state
      ) do
    # Push current state onto undo stack before restoring
    undo_snapshot = {curr_lines, curr_cursor}

    new_state = %{
      state
      | lines: next_lines,
        cursor: next_cursor,
        redo_stack: rest,
        undo_stack: [undo_snapshot | undo]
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
