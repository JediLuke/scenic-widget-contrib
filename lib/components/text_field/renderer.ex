defmodule ScenicWidgets.TextField.Renderer do
  @multiline_row_y_offset 4

  @moduledoc """
  Rendering logic for the TextField component.

  ## Architecture

  The TextField uses a two-panel layout when line numbers are enabled:

  ```
  TextField Frame
  ├── Line Number Gutter (fixed width, vertical scroll only)
  │   └── Scissor clip (gutter width × frame height)
  │       └── Group (translated by vertical scroll offset only)
  │           └── Line number primitives
  │
  └── Text Content Area (remaining width, full scroll)
      └── Scissor clip (content width × frame height)
          └── Group (translated by both scroll offsets)
              └── Text line primitives
              └── Cursor
              └── Selection
  ```

  Key features:
  - Line numbers scroll vertically WITH text but NOT horizontally
  - Both areas share the same vertical scroll state
  - Primitives are managed dynamically (no pre-allocation needed)
  - When `show_line_numbers: false`, only text content area is rendered
  """

  alias Scenic.Graph
  alias Scenic.Primitives
  alias ScenicWidgets.TextField.State

  @doc "How far below the top of a multi-line field its first row is, not scrolled."
  def rows_top, do: @multiline_row_y_offset

  # The top of a row's box — the selection, a search match, the cursor. In
  # multi-line mode rows stack from the top; in single-line mode the text is
  # CENTRED in the frame (it is drawn with text_base: :middle), so a box
  # placed by the stacking formula sits a little high. Visible in a search
  # bar, where the field is barely taller than the line.
  def row_top(%State{mode: :single_line} = state, _row),
    do: state.frame.size.height / 2 - State.line_height(state) / 2

  def row_top(%State{} = state, row),
    do: (row - 1) * State.line_height(state) + @multiline_row_y_offset

  alias ScenicWidgets.TextField.{Annotations, Decorations, RowButtons}
  alias ScenicWidgets.TextField.MatchingBrace
  alias ScenicWidgets.TextField.Wrapping
  require Logger

  @doc """
  Initial render of the TextField component.
  Scrollbars are rendered inside content_group to ensure proper z-order.
  """
  def initial_render(graph, %State{} = state) do
    graph
    |> render_background(state)
    |> render_border(state)
    |> render_gutter_and_content(state)
    |> RowButtons.render(state)
  end

  @doc """
  Materializes the folded and wrapped display projection when its inputs change.

  This belongs outside the wheel-event hot path: a display projection can be
  expensive for a large wrapped document, while scrolling changes only which
  cached rows are visible.
  """
  def prepare_display_cache(%State{} = state) do
    state = memo_semantic_text(state)

    if display_cache_valid?(state) do
      state
    else
      {display_lines, mapping, memo} = build_display_projection_with_memo(state)

      %{
        state
        | display_cache_key: display_cache_key(state),
          display_lines: display_lines,
          display_line_mapping: mapping,
          wrap_memo: memo
      }
    end
  end

  # Every content rebuild (a selection change, a scroll past the drawn
  # window) draws the hidden semantic primitive, and joining a 100,000-line
  # document for it took ~50 ms each time (QA B-352). Join once per text.
  defp memo_semantic_text(%State{lines: lines, semantic_text: {lines, _text}} = state),
    do: state

  defp memo_semantic_text(%State{} = state),
    do: %{state | semantic_text: {state.lines, State.get_text(state)}}

  defp semantic_text(%State{lines: lines, semantic_text: {lines, text}}), do: text
  defp semantic_text(%State{} = state), do: State.get_text(state)

  defp display_cache_key(%State{} = state) do
    {state.lines, state.folds, state.wrap_mode, content_area_width(state), state.font,
     state.tab_width, Decorations.fill(state.decorations),
     Decorations.collapsed(state.decorations)}
  end

  defp display_cache_valid?(%State{} = state) do
    is_list(state.display_lines) and is_list(state.display_line_mapping) and
      state.display_cache_key == display_cache_key(state)
  end

  # The folded+wrapped projection — `{display_lines, mapping}` — for this
  # state: the cached one when its inputs are unchanged, otherwise built (and
  # NOT stored: the caller may hold a state it cannot write back). Every
  # source→display question should go through here rather than re-wrapping
  # the document; on a large wrapped file that walk is the whole cost of a
  # cursor move.
  defp projection(%State{} = state) do
    if display_cache_valid?(state),
      do: {state.display_lines, state.display_line_mapping},
      else: build_display_projection(state)
  end

  @doc """
  Update render - intelligently updates only what changed.
  """
  def update_render(graph, old_state, new_state) do
    # A changed gutter width moves everything beside it.
    if old_state.line_number_width != new_state.line_number_width do
      rebuild_gutter_and_content(graph, new_state)
    else
      graph
      |> update_border_if_changed(old_state, new_state)
      |> update_content(old_state, new_state)
      |> update_gutter(old_state, new_state)
    end
    |> put_row_buttons(old_state, new_state)
  end

  # Whatever was drawn anew is over them otherwise. There are none in most fields.
  defp put_row_buttons(graph, %State{buttons: nil}, %State{buttons: nil}), do: graph
  defp put_row_buttons(graph, _old_state, new_state), do: RowButtons.render(graph, new_state)

  # The content area is rebuilt at most once an update, however many reasons
  # there are for it: each costs a screenful of primitives (10-25 ms), and
  # Enter on a selection used to pay for two or three.
  defp update_content(graph, old_state, new_state) do
    if content_stale?(old_state, new_state) do
      rebuild_content_area(graph, new_state)
    else
      graph
      |> translate_content_scroll(old_state, new_state)
      |> update_lines_if_changed(old_state, new_state)
      |> update_semantic_if_changed(old_state, new_state)
      |> update_matching_braces_if_changed(old_state, new_state)
      |> update_cursor_guides_if_changed(old_state, new_state)
      |> update_cursor_if_changed(old_state, new_state)
      |> update_scrollbar_thumbs(old_state.scroll, new_state.scroll, new_state)
    end
  end

  # Whether a change needs primitives added or removed, which modifying the
  # ones there cannot do.
  defp content_stale?(old_state, new_state) do
    visible_window_changed?(old_state, new_state) or
      old_state.selection != new_state.selection or
      old_state.search_matches != new_state.search_matches or
      old_state.search_current_index != new_state.search_current_index or
      old_state.folds != new_state.folds or
      old_state.highlights != new_state.highlights or
      old_state.highlight_styles != new_state.highlight_styles or
      old_state.annotation_tip != new_state.annotation_tip or
      decorations_stale?(old_state, new_state) or
      scrollbars_differ?(old_state.scroll, new_state.scroll) or
      lines_need_rebuild?(old_state, new_state) or
      placeholder_visible?(old_state) != placeholder_visible?(new_state)
  end

  # An edit that keeps the row count edits the primitives that exist, i.e.
  # only the ones inside the rendered window: a rebuild would make every
  # keystroke in a long file pay for a screenful. Highlighted rows are groups
  # of runs, not one text primitive, so with highlighting on the rebuild is
  # the simple correct path.
  defp lines_need_rebuild?(%State{lines: lines}, %State{lines: lines}), do: false

  defp lines_need_rebuild?(old_state, new_state),
    do:
      highlighting_active?(new_state) or
        length(wrap_lines(old_state)) != length(wrap_lines(new_state))

  # Row rectangles are as wide as the content, so a longer line stretches them.
  defp decorations_stale?(%State{decorations: nil}, %State{decorations: nil}), do: false

  defp decorations_stale?(old_state, new_state),
    do:
      old_state.decorations != new_state.decorations or
        old_state.scroll.content_width != new_state.scroll.content_width

  defp scrollbars_differ?(old_scroll, new_scroll) do
    alias Widgex.Scroll.ScrollState

    ScrollState.scrollable_x?(old_scroll) != ScrollState.scrollable_x?(new_scroll) or
      ScrollState.scrollable_y?(old_scroll) != ScrollState.scrollable_y?(new_scroll)
  end

  defp update_gutter(graph, %State{show_line_numbers: true} = old_state, new_state) do
    if gutter_stale?(old_state, new_state),
      do: rebuild_gutter(graph, new_state),
      else: update_gutter_scroll(graph, old_state, new_state)
  end

  defp update_gutter(graph, _old_state, _new_state), do: graph

  # Line numbers sit on display rows, so a changed row count moves them even
  # when no line was added.
  defp gutter_stale?(old_state, new_state) do
    visible_window_changed?(old_state, new_state) or
      old_state.folds != new_state.folds or
      old_state.fold_hover_line != new_state.fold_hover_line or
      old_state.decorations != new_state.decorations or
      old_state.annotations != new_state.annotations or
      old_state.annotation_hover != new_state.annotation_hover or
      (old_state.lines != new_state.lines and
         (length(old_state.lines) != length(new_state.lines) or
            length(wrap_lines(old_state)) != length(wrap_lines(new_state))))
  end

  defp render_gutter_menu_layer(graph, %State{gutter_menu: nil}, _x_shift, _id), do: graph

  defp render_gutter_menu_layer(graph, %State{} = state, x_shift, id) do
    rows = gutter_menu_rows(state)
    theme = gutter_menu_theme(state)
    bounds = gutter_menu_bounds(state, rows, theme)
    bounds = %{bounds | x: bounds.x + x_shift}

    ScenicWidgets.Menu.Dropdown.render(graph, rows, bounds,
      theme: theme,
      hovered: Map.get(state.gutter_menu, :hovered),
      hovered_select_option: Map.get(state.gutter_menu, :hovered_option),
      show_shortcuts: false,
      id: id
    )
  end

  @doc false
  def gutter_menu_rows(%State{} = state) do
    alias ScenicWidgets.Menu.Model.{Item, Select}

    [
      %Select{
        id: :gutter_fold_level,
        label: "Set Fold Level",
        value: state.fold_level,
        options: Enum.map(1..5, &{&1, "Level #{&1}"}),
        option_width: 90,
        closed_caret: :left,
        expanded?: Map.get(state.gutter_menu, :select_expanded?, false)
      },
      %Item{id: :gutter_clear_folds, label: "Clear All Folds"}
    ]
  end

  @doc false
  def gutter_menu_theme(%State{} = state) do
    c = state.colors

    Map.merge(
      %{
        dropdown_bg: c.background,
        dropdown_border: c.border,
        item_text_color: c.text,
        item_hover_bg: c.selection,
        item_hover_text_color: c.background,
        font: state.font.name,
        dropdown_font_size: 14,
        dropdown_item_height: 30,
        dropdown_divider_height: 10,
        dropdown_padding: 4,
        dropdown_width: 240,
        dropdown_column_gap: 16
      },
      state.gutter_menu_theme || %{}
    )
  end

  @doc false
  def gutter_menu_bounds(%State{} = state, rows \\ nil, theme \\ nil) do
    rows = rows || gutter_menu_rows(state)
    theme = theme || gutter_menu_theme(state)
    %{x: click_x, y: click_y} = state.gutter_menu
    width = theme.dropdown_width
    height = ScenicWidgets.Menu.Dropdown.content_height(rows, theme)
    max_x = max(state.frame.size.width - width, 0)

    # Keep the popup wholly in the document layer whenever the pane has room.
    # The gutter and document are independently clipped Scenic scripts; a
    # glyph crossing their seam is rasterised twice and its two clipped halves
    # can have visibly different hinting/weight.
    x = min(max(click_x, state.line_number_width), max_x)
    y = min(click_y, max(state.frame.size.height - height, 0))

    ScenicWidgets.Menu.Dropdown.layout(rows, theme,
      x: x,
      y: y,
      width: width,
      max_height: state.frame.size.height - y
    )
  end

  # Rebuild both gutter and content when gutter width changes
  defp rebuild_gutter_and_content(graph, %State{show_line_numbers: true} = state) do
    graph
    |> rebuild_gutter(state)
    |> rebuild_content_area(state)
  end

  defp rebuild_gutter_and_content(graph, %State{show_line_numbers: false} = state) do
    rebuild_content_area(graph, state)
  end

  @doc """
  Quick update for cursor visibility (blink animation).
  """
  def update_cursor_visibility(graph, %State{focused: focused, cursor_visible: cursor_visible}) do
    should_show_cursor = focused and cursor_visible

    graph
    |> Graph.modify(:cursor, fn primitive ->
      Primitives.update_opts(primitive, hidden: !should_show_cursor)
    end)
  end

  # ===== INITIAL RENDER HELPERS =====

  defp render_background(graph, %State{colors: %{background: :clear}}), do: graph

  defp render_background(graph, %State{frame: frame, colors: colors}) do
    graph
    |> Primitives.rect(
      {frame.size.width, frame.size.height},
      fill: colors.background,
      id: :background
    )
  end

  defp render_border(graph, %State{frame: frame, colors: colors, focused: focused} = state) do
    border_color = if focused, do: colors.focused_border, else: colors.border
    {w, h} = {frame.size.width, frame.size.height}
    sides = state.border_sides || [:top, :right, :bottom, :left]

    # One line per requested side, grouped under :border. The stroke lives on
    # the group so update_border_if_changed can restyle every side with a
    # single Graph.modify (children inherit the group's stroke).
    graph
    |> Primitives.group(
      fn g -> Enum.reduce(sides, g, &border_line(&2, &1, w, h)) end,
      stroke: {1, border_color},
      id: :border
    )
  end

  defp border_line(g, :top, w, _h), do: Primitives.line(g, {{0, 0}, {w, 0}})
  defp border_line(g, :bottom, w, h), do: Primitives.line(g, {{0, h}, {w, h}})
  defp border_line(g, :left, _w, h), do: Primitives.line(g, {{0, 0}, {0, h}})
  defp border_line(g, :right, w, h), do: Primitives.line(g, {{w, 0}, {w, h}})

  # Render both the gutter (line numbers) and text content areas
  defp render_gutter_and_content(graph, %State{show_line_numbers: false} = state) do
    # No line numbers - just render text content area taking full width
    render_text_content_area(graph, state, 0, state.frame.size.width)
  end

  defp render_gutter_and_content(
         graph,
         %State{show_line_numbers: true, line_number_width: gutter_width} = state
       ) do
    content_width = state.frame.size.width - gutter_width

    graph
    |> render_line_number_gutter(state, gutter_width)
    |> render_text_content_area(state, gutter_width, content_width)
  end

  # Render the line number gutter with its own scissor clip
  # Scrolls vertically with text but NOT horizontally
  defp render_line_number_gutter(graph, %State{} = state, gutter_width) do
    frame_height = state.frame.size.height
    scroll = state.scroll
    line_height = State.line_height(state)

    # Build line number to source line mapping for wrapped lines
    # This returns one entry per DISPLAY line
    {_display_lines, line_mapping} = projection(state)
    # Only a folded or hovered line draws a triangle, so only those are asked
    # whether they fold. Every header in the document cost ~43 ms in a
    # 100,000-line file, each time a scroll moved the drawn window (QA B-352).
    foldable_lines =
      (state.folds || MapSet.new())
      |> MapSet.put(state.fold_hover_line)
      |> Enum.filter(
        &(is_integer(&1) and ScenicWidgets.TextField.Folding.foldable?(state.lines, &1))
      )
      |> MapSet.new()

    Primitives.group(
      graph,
      fn outer_g ->
        # Inner group that scrolls vertically
        Primitives.group(
          outer_g,
          fn inner_g ->
            # Render line numbers for each display line
            {gutter_first, gutter_last} = State.visible_display_range(state, length(line_mapping))

            rows =
              line_mapping
              |> Enum.with_index(1)
              |> Enum.filter(fn {_entry, n} -> n >= gutter_first and n <= gutter_last end)

            rows
            |> Enum.reduce(
              render_annotations(inner_g, state, rows, line_height),
              fn {{source_line_num, row_kind}, display_line_num}, g ->
                y_pos = (display_line_num - 1) * line_height + line_height
                # Right-align, clear of the mark column when there is one
                x_pos = gutter_width - State.mark_column_width(state) - 10

                # Only show line number for first display line of each source line
                line_text = if row_kind == :first, do: "#{source_line_num}", else: ""

                g
                |> maybe_render_fold_triangle(
                  state,
                  source_line_num,
                  display_line_num,
                  row_kind,
                  foldable_lines,
                  line_height
                )
                |> Primitives.text(
                  line_text,
                  translate: {x_pos, y_pos},
                  fill: state.colors.line_numbers,
                  font_size: state.font.size,
                  text_align: :right,
                  id: {:line_number, display_line_num}
                )
                |> render_decoration_mark(state, source_line_num, row_kind, y_pos)
              end
            )
          end,
          id: :gutter_content,
          # Only vertical scroll
          translate: {0, -scroll.offset_y}
        )
        |> render_gutter_menu_layer(state, 0, :gutter_context_menu_gutter)
      end,
      id: :gutter_group,
      scissor: {gutter_width, frame_height}
    )
  end

  defp maybe_render_fold_triangle(
         graph,
         state,
         source_line,
         display_line,
         :first,
         foldable_lines,
         line_height
       ) do
    folded? = MapSet.member?(state.folds || MapSet.new(), source_line)
    hovered? = state.fold_hover_line == source_line

    if MapSet.member?(foldable_lines, source_line) and (folded? or hovered?) do
      cx = State.annotation_width(state) + 7
      # Line numbers are baseline-positioned at the bottom of the row. Their
      # optical centre is therefore below the geometric half-height.
      cy = display_line * line_height - state.font.size * 0.35
      size = 5

      points =
        if folded? do
          {{cx - 2, cy - size}, {cx - 2, cy + size}, {cx + size, cy}}
        else
          {{cx - size, cy - 2}, {cx + size, cy - 2}, {cx, cy + size}}
        end

      Primitives.triangle(graph, points,
        fill: state.colors.line_numbers,
        id: {:fold_toggle, source_line}
      )
    else
      graph
    end
  end

  defp maybe_render_fold_triangle(graph, _state, _source, _display, _kind, _foldable, _height),
    do: graph

  # ── The column of notes ──

  defp render_annotations(graph, state, rows, line_height) do
    case State.annotation_width(state) do
      0 -> graph
      width -> render_annotations(graph, state, rows, line_height, width)
    end
  end

  defp render_annotations(graph, %State{annotations: annotations} = state, rows, height, width) do
    # A line is where its first row is. The rows it is wrapped into are not said
    # anything beside, but light up with it.
    row_of = for {{line, :first}, row} <- rows, into: %{}, do: {line, row}

    graph = annotation_hover(graph, state, rows, height, width)
    lines = row_of |> Map.keys() |> Enum.sort()

    annotations
    |> Annotations.drawn(lines)
    |> Enum.reduce(graph, fn {line, key, new?, said?}, graph ->
      row = Map.fetch!(row_of, line)

      graph
      |> annotation_rule(state, new? and line > 1, row, width)
      |> annotation_note(state, said?, Map.fetch!(annotations.notes, key), row, height)
    end)
  end

  defp annotation_hover(graph, %State{annotation_hover: nil}, _rows, _height, _width), do: graph

  defp annotation_hover(graph, %State{annotation_hover: key} = state, rows, height, width) do
    for {{line, kind}, row} <- rows,
        kind != :filler,
        Annotations.at(state.annotations, line) == key,
        reduce: graph do
      graph ->
        Primitives.rect(graph, {width - 2, height},
          fill: State.annotation_color(state, :hover_bg),
          translate: {0, row_top(state, row)}
        )
    end
  end

  defp annotation_rule(graph, _state, false, _row, _width), do: graph

  defp annotation_rule(graph, state, true, row, width) do
    y = row_top(state, row)

    Primitives.line(graph, {{0, y}, {width - 2, y}},
      stroke: {1, State.annotation_color(state, :rule)}
    )
  end

  defp annotation_note(graph, _state, false, _note, _row, _height), do: graph

  defp annotation_note(graph, state, true, %{text: text, tone: tone}, row, height) do
    size = State.annotation_font_size(state)

    Primitives.text(graph, text,
      # The middles of the two sizes are level.
      translate: {State.annotation_padding(), row * height - (state.font.size - size) * 0.35},
      fill: State.annotation_color(state, tone),
      font: state.font.name,
      font_size: size,
      id: {:annotation, row}
    )
  end

  # What more there is to say of the line the pointer rests on: a panel over the
  # text, under the line or, near the foot of the view, above it.
  defp render_annotation_tip(graph, %State{annotation_tip: nil}, _width), do: graph

  defp render_annotation_tip(graph, %State{annotation_tip: line} = state, content_width) do
    key = Annotations.at(state.annotations, line)

    case Map.fetch!(state.annotations.notes, key).tip do
      [] -> graph
      tip -> annotation_panel(graph, state, line, tip, content_width)
    end
  end

  defp annotation_panel(graph, state, line, tip, content_width) do
    size = State.annotation_font_size(state) + 1
    char = State.char_width(state) * size / state.font.size
    # Not wider than is easily read, however wide the text is.
    room = trunc(max(content_width - 40, 40) / char)
    tip = Annotations.fold(tip, room |> max(1) |> min(90))
    width = (tip |> Enum.map(&String.length/1) |> Enum.max()) * char + 20
    step = size * 1.35
    height = length(tip) * step + 14

    line_height = State.line_height(state)
    {row, _col} = source_to_display_cursor(state, {line, 1})
    top = row_top(state, row) - state.scroll.offset_y
    under = top + line_height + 4
    y = if under + height > state.frame.size.height, do: max(top - height - 4, 0), else: under

    Primitives.group(
      graph,
      fn g ->
        g =
          Primitives.rrect(g, {width, height, 4},
            fill: State.annotation_color(state, :tip_bg),
            stroke: {1, State.annotation_color(state, :tip_border)}
          )

        for {text, n} <- Enum.with_index(tip, 1), reduce: g do
          g ->
            Primitives.text(g, text,
              translate: {10, 7 + n * step - size * 0.35},
              fill: State.annotation_color(state, if(n == 1, do: :tip_text, else: :tip_dim)),
              font: state.font.name,
              font_size: size,
              id: {:annotation_tip, n}
            )
        end
      end,
      id: :annotation_tip,
      translate: {10, y}
    )
  end

  # The mark beside a decorated line's number, in the gutter's own column.
  defp render_decoration_mark(
         graph,
         %State{decorations: %{marks: marks}} = state,
         source_line,
         :first,
         y_pos
       )
       when is_map_key(marks, source_line) do
    Primitives.text(graph, Map.fetch!(marks, source_line),
      translate: {state.line_number_width - State.mark_column_width(state), y_pos},
      fill: State.decoration_color(state, :mark),
      font: state.font.name,
      font_size: state.font.size,
      id: {:decoration_mark, source_line}
    )
  end

  defp render_decoration_mark(graph, _state, _source_line, _kind, _y_pos), do: graph

  # ===== ROW DECORATIONS =====
  #
  # Drawn under the selection, the search matches and the text, for the rows
  # in the render window only:
  #
  #   1. one flat rectangle for each run of filler rows (hatching them cost
  #      ~50 primitives a row, the whole measured price of decorations);
  #   2. a full-width rectangle behind every display row of a `line_bg` line;
  #   3. a full-width rectangle behind each collapsed row;
  #   4. a stronger one over each `ranges` span, placed by the functions the
  #      search matches use, so tabs and wrap breaks are honoured.
  defp render_decorations(graph, %State{decorations: nil}), do: graph

  defp render_decorations(graph, %State{decorations: decorations} = state) do
    {display_lines, mapping} = projection(state)
    {first, last} = State.visible_display_range(state, length(display_lines))
    rows = mapping |> Enum.slice((first - 1)..(last - 1)//1) |> Enum.with_index(first)
    # The rectangles scroll sideways with the text: as wide as it can go.
    width = max(state.scroll.content_width, state.frame.size.width)

    graph
    |> render_filler_runs(state, rows, width)
    |> render_line_backgrounds(state, rows, decorations.line_bg, width)
    |> render_collapsed_bands(state, rows, width)
    |> render_decoration_ranges(state, decorations.ranges, display_lines, mapping, first, last)
  end

  defp render_filler_runs(graph, state, rows, width) do
    rows
    |> Enum.chunk_by(fn {{_source, kind}, _row} -> kind == :filler end)
    |> Enum.filter(&match?([{{_source, :filler}, _row} | _], &1))
    |> Enum.reduce(graph, fn [{_entry, first_row} | _] = run, g ->
      Primitives.rect(g, {width, length(run) * State.line_height(state)},
        fill: State.decoration_color(state, :filler_bg),
        translate: {0, row_top(state, first_row)},
        id: {:decoration_filler, first_row}
      )
    end)
  end

  defp render_line_backgrounds(graph, state, rows, line_bg, width) do
    for {{source, row_kind}, row} when row_kind != :filler and is_map_key(line_bg, source) <-
          rows,
        reduce: graph do
      g ->
        Primitives.rect(g, {width, State.line_height(state)},
          fill: State.decoration_style(state, Map.fetch!(line_bg, source)).bg,
          translate: {0, row_top(state, row)},
          id: {:decoration_bg, row}
        )
    end
  end

  defp render_collapsed_bands(graph, state, rows, width) do
    for {{_source, :collapsed}, row} <- rows, reduce: graph do
      g ->
        Primitives.rect(g, {width, State.line_height(state)},
          fill: State.decoration_color(state, :collapsed_bg),
          translate: {0, row_top(state, row)},
          id: {:decoration_collapsed, row}
        )
    end
  end

  defp render_decoration_ranges(graph, _state, ranges, _lines, _mapping, _first, _last)
       when map_size(ranges) == 0,
       do: graph

  defp render_decoration_ranges(graph, state, ranges, display_lines, mapping, first, last) do
    runs =
      display_lines |> windowed_source_runs(mapping, first, last) |> Map.take(Map.keys(ranges))

    texts = run_source_texts(state.lines, runs)

    for {line, {first_row, segments, _summary}} <- runs,
        source_text = Map.fetch!(texts, line),
        rows = segment_rows(segments, source_text, first_row),
        {{from, to, kind}, index} <- ranges |> Map.fetch!(line) |> Enum.with_index(),
        {{x, width, row}, piece} <-
          rows |> match_pieces(from, to - from, first, last, state) |> Enum.with_index(),
        reduce: graph do
      g ->
        Primitives.rect(g, {max(1, width), State.line_height(state)},
          fill: State.decoration_style(state, kind).strong,
          translate: {10 + x, row_top(state, row)},
          id: {:decoration_range, line, index, piece}
        )
    end
  end

  # A source line's segments with where each starts in it and the spaces that
  # hang off its end, paired with their display rows: what `match_pieces/6`
  # places a span of the line's text on.
  defp segment_rows(segments, source_text, first_row) do
    segments
    |> segment_source_starts(source_text)
    |> with_hanging_spaces(String.length(source_text))
    |> Enum.with_index(first_row)
  end

  # Render the main text content area with full scrolling
  defp render_text_content_area(graph, %State{} = state, x_offset, content_width) do
    frame_height = state.frame.size.height
    scroll = state.scroll
    line_height = State.line_height(state)
    text_padding = 10

    # Calculate wrapped display lines
    display_lines = wrap_lines(state)

    # text_y_offset no longer used - single-line mode uses text_base: :middle
    text_y_offset = 0

    Primitives.group(
      graph,
      fn outer_g ->
        outer_g
        |> render_cursor_guides(state, content_width, frame_height, text_padding, line_height)
        # Inner group that scrolls both directions
        |> Primitives.group(
          fn inner_g ->
            inner_g
            |> render_semantic_content(state)
            |> render_decorations(state)
            |> render_selection(state)
            |> render_search_matches(state)
            |> render_matching_braces(state, text_padding, line_height)
            |> render_text_lines(state, display_lines, text_padding, line_height, text_y_offset)
            |> render_cursor(state, text_padding, line_height, text_y_offset)
          end,
          id: :text_content,
          translate: {-scroll.offset_x, -scroll.offset_y}
        )
        # Render scrollbars INSIDE content_group, after text, so they're on top
        |> render_scrollbars_in_content(state, content_width, frame_height)
        |> render_annotation_tip(state, content_width)
        # The menu is repeated into each independently clipped layer. Scenic
        # compiles the gutter and document into separate scripts; a root-level
        # overlay could cover the gutter yet still sit beneath document glyphs.
        |> render_gutter_menu_layer(state, -x_offset, :gutter_context_menu_content)
      end,
      id: :content_group,
      translate: {x_offset, 0},
      scissor: {content_width, frame_height}
    )
  end

  defp render_matching_braces(graph, state, padding, line_height) do
    geometries = matching_brace_geometries(state, padding, line_height)

    [:matching_brace_current, :matching_brace_partner]
    |> Enum.reduce(graph, fn id, acc ->
      {size, translate, hidden?} = Map.get(geometries, id, {{1, line_height}, {0, 0}, true})

      Primitives.rect(acc, size,
        id: id,
        translate: translate,
        fill: :clear,
        stroke: {1, State.color(state, :matching_brace)},
        hidden: hidden?
      )
    end)
  end

  defp render_cursor_guides(graph, state, width, height, padding, line_height) do
    {x, y} = cursor_guide_position(state, padding, line_height)
    color = State.color(state, :cursor_guide)

    graph
    |> Primitives.rect({width, line_height},
      id: :current_line_highlight,
      translate: {0, y},
      fill: color,
      hidden: not state.highlight_current_line
    )
    |> Primitives.rect({max(1, State.char_width(state)), height},
      id: :current_column_highlight,
      translate: {x, 0},
      fill: color,
      hidden: not state.highlight_current_column
    )
  end

  defp cursor_guide_position(state, padding, line_height) do
    {display_line, display_col} = source_to_display_cursor(state, state.cursor)
    display_text = Enum.at(wrap_lines(state), display_line - 1, "")

    {
      padding + width_before_display_col(state, display_text, display_col) -
        state.scroll.offset_x,
      (display_line - 1) * line_height + @multiline_row_y_offset - state.scroll.offset_y
    }
  end

  defp matching_brace_geometries(%State{show_matching_brace: false}, _padding, _height),
    do: %{}

  defp matching_brace_geometries(state, padding, line_height) do
    case MatchingBrace.find(state.lines, state.cursor) do
      nil ->
        %{}

      {current, partner} ->
        [{current, :matching_brace_current}, {partner, :matching_brace_partner}]
        |> Map.new(fn {{line, col}, id} ->
          {display_line, display_col} = source_to_display_cursor(state, {line, col})
          display_text = Enum.at(wrap_lines(state), display_line - 1, "")
          before = String.slice(display_text, 0, max(0, display_col - 1))
          x = padding + State.string_width(state, before)
          y = (display_line - 1) * line_height + @multiline_row_y_offset

          width =
            max(2, State.string_width(state, String.at(display_text, display_col - 1) || " "))

          {id, {{width, line_height}, {x, y}, false}}
        end)
    end
  end

  # Render scrollbars inside content_group (positioned relative to content area)
  # A one-line input follows its caret horizontally; it never has enough
  # vertical room for scrollbar chrome, and the clipped moving text is the
  # conventional overflow affordance for form fields.
  defp render_scrollbars_in_content(graph, %State{mode: :single_line}, _width, _height),
    do: graph

  defp render_scrollbars_in_content(
         graph,
         %State{scroll: scroll} = state,
         content_width,
         frame_height
       ) do
    scrollbar_width = 10
    scrollbar_padding = 2
    colors = {State.color(state, :scrollbar_track), State.color(state, :scrollbar_thumb)}

    graph
    |> render_v_scrollbar_in_content(
      scroll,
      content_width,
      frame_height,
      scrollbar_width,
      scrollbar_padding,
      colors
    )
    |> render_h_scrollbar_in_content(
      scroll,
      content_width,
      frame_height,
      scrollbar_width,
      scrollbar_padding,
      colors
    )
  end

  defp render_v_scrollbar_in_content(
         graph,
         scroll,
         content_width,
         frame_height,
         scrollbar_width,
         scrollbar_padding,
         {track_color, thumb_color}
       ) do
    if Widgex.Scroll.ScrollState.scrollable_y?(scroll) do
      # Position at right edge of content area
      track_x = content_width - scrollbar_width - scrollbar_padding
      track_height = frame_height - scrollbar_padding * 2

      # Reduce height if horizontal scrollbar exists
      track_height =
        if Widgex.Scroll.ScrollState.scrollable_x?(scroll) do
          track_height - scrollbar_width - scrollbar_padding
        else
          track_height
        end

      {thumb_y_ratio, thumb_height_ratio} = Widgex.Scroll.ScrollState.scrollbar_thumb(scroll, :y)
      scale = track_height / scroll.viewport_height
      thumb_height = max(thumb_height_ratio * scale, 20)
      thumb_y = thumb_y_ratio * scale

      graph
      |> Primitives.rrect({scrollbar_width, track_height, 4},
        id: :scrollbar_y_track,
        fill: track_color,
        translate: {track_x, scrollbar_padding}
      )
      |> Primitives.rrect({scrollbar_width, thumb_height, 4},
        id: :scrollbar_y_thumb,
        fill: thumb_color,
        translate: {track_x, scrollbar_padding + thumb_y}
      )
    else
      graph
    end
  end

  defp render_h_scrollbar_in_content(
         graph,
         scroll,
         content_width,
         frame_height,
         scrollbar_width,
         scrollbar_padding,
         {track_color, thumb_color}
       ) do
    if Widgex.Scroll.ScrollState.scrollable_x?(scroll) do
      # Position at bottom of content area
      track_x = scrollbar_padding
      track_y = frame_height - scrollbar_width - scrollbar_padding
      track_width = content_width - scrollbar_padding * 2

      # Reduce width if vertical scrollbar exists
      track_width =
        if Widgex.Scroll.ScrollState.scrollable_y?(scroll) do
          track_width - scrollbar_width - scrollbar_padding
        else
          track_width
        end

      {thumb_x_ratio, thumb_width_ratio} = Widgex.Scroll.ScrollState.scrollbar_thumb(scroll, :x)
      scale = track_width / scroll.viewport_width
      thumb_width = max(thumb_width_ratio * scale, 20)
      thumb_x = thumb_x_ratio * scale

      graph
      |> Primitives.rrect({track_width, scrollbar_width, 4},
        id: :scrollbar_x_track,
        fill: track_color,
        translate: {track_x, track_y}
      )
      |> Primitives.rrect({thumb_width, scrollbar_width, 4},
        id: :scrollbar_x_thumb,
        fill: thumb_color,
        translate: {track_x + thumb_x, track_y}
      )
    else
      graph
    end
  end

  # Render all text lines
  # Uses explicit x-positioning for indentation because Scenic renders
  # leading spaces as zero-width
  # For single-line mode, uses text_base: :middle for perfect vertical centering
  defp render_text_lines(
         graph,
         %State{} = state,
         display_lines,
         x_offset,
         line_height,
         _text_y_offset \\ 0
       ) do
    # Draw only the lines that can be seen (plus a small buffer). Each is
    # positioned at its ABSOLUTE y, so the content group's scroll translate
    # keeps working unchanged. Rendering an entire document builds one
    # primitive per line — seconds of work on a large file.
    {first, last} = State.visible_display_range(state, length(display_lines))
    row_segments = highlight_row_segments(state, display_lines, first, last)

    if placeholder_showing?(state, display_lines) do
      render_placeholder(graph, state, x_offset)
    else
      render_lines(graph, state, display_lines, x_offset, line_height, first, last, row_segments)
    end
  end

  # An empty field that was given words for it draws what it is for, dimmed,
  # instead of nothing. It is never part of the document and it goes the moment there is
  # any content.
  defp placeholder_showing?(%State{placeholder: p}, _lines) when not is_binary(p), do: false

  defp placeholder_showing?(_state, lines), do: lines == [""] or lines == []

  # Where the first line of text would be.
  defp render_placeholder(graph, %State{frame: frame} = state, x_offset) do
    {y, base} =
      case state.mode do
        :single_line -> {frame.size.height / 2 + 2, :middle}
        _ -> {State.line_height(state), :alphabetic}
      end

    Primitives.text(graph, state.placeholder,
      translate: {x_offset, y},
      fill: State.color(state, :placeholder),
      font_size: state.font.size,
      font: state.font.name,
      text_base: base,
      id: :placeholder_text
    )
  end

  defp render_lines(
         graph,
         %State{mode: mode, frame: frame} = state,
         display_lines,
         x_offset,
         line_height,
         first,
         last,
         row_segments
       ) do
    collapsed_rows = collapsed_rows(state, first, last)

    display_lines
    |> Enum.slice(first - 1, max(last - first + 1, 0))
    |> Enum.with_index(first)
    |> Enum.reduce(graph, fn {line_text, line_num}, g ->
      # For single-line mode, use text_base: :middle and center in frame
      # For multi-line, use standard baseline positioning
      # Small +2 adjustment accounts for visual centering vs typographic middle
      {y_pos, text_opts} =
        case mode do
          :single_line ->
            {frame.size.height / 2 + 2, [text_base: :middle]}

          _ ->
            {(line_num - 1) * line_height + line_height, []}
        end

      case Map.get(row_segments, line_num) do
        {segment_text, spans} when spans != [] ->
          render_highlighted_row(g, state, line_num, segment_text, spans, x_offset, y_pos)

        _ ->
          # Expand tabs and get indent width + trimmed content
          # Scenic renders leading spaces as zero-width, so we position explicitly
          {indent_width, content} = State.expand_tabs_with_indent(state, line_text)
          line_x = x_offset + indent_width

          Primitives.text(
            g,
            content,
            [
              {:translate, {line_x, y_pos}},
              {:fill,
               if(line_num in collapsed_rows,
                 do: State.decoration_color(state, :collapsed_text),
                 else: state.colors.text
               )},
              {:font_size, state.font.size},
              {:font, state.font.name},
              {:id, {:text_line, line_num}}
              | text_opts
            ]
          )
      end
    end)
  end

  # The rows of first..last that stand for lines not shown.
  defp collapsed_rows(state, first, last) do
    if map_size(Decorations.collapsed(state.decorations)) == 0 do
      []
    else
      {_lines, mapping} = projection(state)

      for {{_source, :collapsed}, row} <-
            mapping |> Enum.slice((first - 1)..(last - 1)//1) |> Enum.with_index(first),
          do: row
    end
  end

  # ===== HIGHLIGHTED ROWS =====
  #
  # A row with token spans is drawn as one text primitive per RUN — Scenic
  # text has a single fill and font, so a keyword in bold next to plain text
  # is two primitives. Positions come from measured widths (every face of
  # the family shares the monospace advance), so runs sit on the same grid
  # as the plain row they replace. Only the rows in the render window are
  # ever split, and only while the published text still equals the row's
  # current text — a lexer that lags typing colours nothing wrong.

  # %{display_row => {segment_text_with_tabs_expanded, [{start, end, style}]}}
  # for the visible rows whose source line has current, non-empty highlights.
  defp highlight_row_segments(
         %State{highlights: highlights, highlight_styles: styles} = state,
         display_lines,
         first,
         last
       )
       when is_map(highlights) and map_size(highlights) > 0 and map_size(styles) > 0 and
              state.mode != :single_line do
    {_lines, mapping} = projection(state)

    runs = windowed_source_runs(display_lines, mapping, first, last)
    texts = run_source_texts(state.lines, runs)

    runs
    |> Enum.reduce(%{}, fn {source, {first_row, segments, _summary}}, acc ->
      source_text = Map.fetch!(texts, source)

      case Map.get(highlights, source) do
        {^source_text, spans} when spans != [] ->
          segments
          |> segment_source_starts(source_text)
          |> Enum.with_index(first_row)
          |> Enum.reduce(acc, fn {{segment, seg_start}, row}, acc2 ->
            case row_spans(state, segment, seg_start, spans, styles) do
              {_expanded, []} -> acc2
              entry -> Map.put(acc2, row, entry)
            end
          end)

        _stale_or_missing ->
          acc
      end
    end)
  end

  defp highlight_row_segments(_state, _display_lines, _first, _last), do: %{}

  # Clip a source line's spans to one wrapped segment, translate them into
  # the segment's tab-expanded coordinates, and resolve their styles.
  defp row_spans(state, segment, seg_start, spans, styles) do
    seg_len = String.length(segment)
    {expanded, positions} = expand_tabs_positions(segment, state.tab_width || 4)

    clipped =
      spans
      |> Enum.flat_map(fn {s, e, class} ->
        a = max(s - seg_start, 0)
        b = min(e - seg_start, seg_len)

        case {b > a, Map.get(styles, class)} do
          {true, %{} = style} -> [{elem(positions, a), elem(positions, b), style}]
          _ -> []
        end
      end)

    {expanded, clipped}
  end

  # {expanded_text, positions} — positions is a tuple mapping every raw
  # grapheme index (and the end index) to its expanded column, so span
  # boundaries survive tab expansion.
  defp expand_tabs_positions(text, tab_width) do
    {chunks, positions, _col} =
      text
      |> String.graphemes()
      |> Enum.reduce({[], [], 0}, fn
        "\t", {chunks, positions, col} ->
          width = tab_width - rem(col, tab_width)
          {[String.duplicate(" ", width) | chunks], [col | positions], col + width}

        grapheme, {chunks, positions, col} ->
          {[grapheme | chunks], [col | positions], col + 1}
      end)

    expanded = chunks |> Enum.reverse() |> IO.iodata_to_binary()
    end_col = String.length(expanded)
    positions_tuple = positions |> Enum.reverse() |> Kernel.++([end_col]) |> List.to_tuple()
    {expanded, positions_tuple}
  end

  defp render_highlighted_row(graph, state, line_num, expanded, spans, x_offset, y_pos) do
    total = String.length(expanded)

    # Styled spans plus the plain gaps between them, in order.
    {runs, cursor} =
      Enum.reduce(spans, {[], 0}, fn {s, e, style}, {acc, pos} ->
        acc = if s > pos, do: [{pos, s, nil} | acc], else: acc
        {[{s, e, style} | acc], max(e, pos)}
      end)

    runs = if cursor < total, do: [{cursor, total, nil} | runs], else: runs

    Primitives.group(
      graph,
      fn g ->
        Enum.reduce(Enum.reverse(runs), g, fn {s, e, style}, g2 ->
          text = String.slice(expanded, s, e - s)
          run_x = x_offset + State.string_width(state, String.slice(expanded, 0, s))
          run_width = State.string_width(state, text)
          render_run(g2, state, text, style, run_x, run_width, y_pos)
        end)
      end,
      id: {:text_line, line_num}
    )
  end

  defp render_run(graph, state, text, style, run_x, run_width, y_pos) do
    style = style || %{}
    fill = Map.get(style, :fill) || state.colors.text
    font = Map.get(style, :font) || state.font.name

    # Scenic draws leading spaces zero-width: shift the text start instead.
    trimmed = String.trim_leading(text, " ")

    lead_x =
      State.string_width(
        state,
        String.duplicate(" ", String.length(text) - String.length(trimmed))
      )

    graph =
      if trimmed == "" do
        graph
      else
        Primitives.text(graph, trimmed,
          translate: {run_x + lead_x, y_pos},
          fill: fill,
          font_size: state.font.size,
          font: font
        )
      end

    if Map.get(style, :underline) do
      y = y_pos + 3

      Primitives.line(graph, {{run_x, y}, {run_x + run_width, y}}, stroke: {1, fill})
    else
      graph
    end
  end

  # Render the cursor
  # text_y_offset is used for vertical centering in single-line mode
  defp render_cursor(
         graph,
         %State{
           cursor: {line, col},
           cursor_visible: visible,
           focused: focused,
           cursor_mode: cursor_mode,
           colors: colors,
           frame: frame,
           mode: mode
         } = state,
         x_offset,
         line_height,
         _text_y_offset \\ 0
       ) do
    # Get cursor position in display line coordinates
    {display_line, display_col} = source_to_display_cursor(state, {line, col})

    # Get the text before cursor to calculate accurate position
    display_lines = wrap_lines(state)
    current_line = Enum.at(display_lines, display_line - 1, "")

    # Calculate cursor X position
    cursor_x = x_offset + width_before_display_col(state, current_line, display_col)

    # For single-line mode, center cursor vertically (text uses text_base: :middle)
    # For multi-line, use standard line-based positioning
    cursor_y =
      case mode do
        :single_line ->
          # Text is centered at frame_height/2 + 2 with text_base: :middle
          # Cursor needs no extra adjustment
          frame.size.height / 2 - line_height / 2

        _ ->
          # Standard multi-line: position at line top + small offset
          (display_line - 1) * line_height + @multiline_row_y_offset
      end

    # Calculate cursor width based on mode
    cursor_width =
      case cursor_mode do
        :cursor -> 2
        :block -> State.char_width(state)
        :hidden -> 0
      end

    should_show = focused and visible and cursor_mode != :hidden

    graph
    |> Primitives.rect(
      {cursor_width, line_height},
      translate: {cursor_x, cursor_y},
      fill: colors.cursor,
      hidden: !should_show,
      id: :cursor
    )
  end

  # Render hidden semantic content for accessibility
  defp render_semantic_content(graph, %State{} = state) do
    graph
    |> Primitives.text(
      semantic_text(state),
      id: :semantic_content,
      hidden: true,
      semantic: semantic_metadata(state)
    )
  end

  # Render selection highlighting
  defp render_selection(graph, %State{selection: nil}), do: graph

  defp render_selection(graph, %State{selection: {start_pos, end_pos}} = state) do
    # Normalize selection
    {{sel_start_line, sel_start_col}, {sel_end_line, sel_end_col}} =
      if start_pos <= end_pos, do: {start_pos, end_pos}, else: {end_pos, start_pos}

    if sel_start_line == sel_end_line and sel_start_col == sel_end_col do
      graph
    else
      render_selection_rectangles(
        graph,
        state,
        {sel_start_line, sel_start_col},
        {sel_end_line, sel_end_col}
      )
    end
  end

  # Handle selection in map format (from buffer state)
  defp render_selection(graph, %State{selection: %{start: start_pos, end: end_pos}} = state) do
    render_selection(graph, %{state | selection: {start_pos, end_pos}})
  end

  # Selection rectangles, one per visible DISPLAY row the selection touches.
  # Rows come from the projection (folds, wrapping) and columns are clipped
  # to each wrapped segment, so a selection across a wrapped paragraph paints
  # exactly the glyphs it covers. Only rows in the render window get
  # primitives; the rest are drawn when the window advances.
  defp render_selection_rectangles(
         graph,
         state,
         {sel_start_line, sel_start_col},
         {sel_end_line, sel_end_col}
       ) do
    x_offset = 10
    line_height = State.line_height(state)
    selection_color = {:color_rgba, State.color(state, :selection)}

    {display_lines, mapping} = projection(state)
    {first, last} = State.visible_display_range(state, length(display_lines))

    runs =
      display_lines
      |> windowed_source_runs(mapping, first, last)
      |> Enum.filter(fn {source, _run} -> source >= sel_start_line and source <= sel_end_line end)
      |> Map.new()

    texts = run_source_texts(state.lines, runs)

    # A collapsed row stands for text that is selected, and is lit as it is.
    graph =
      for {{source, :collapsed}, row} <-
            mapping |> Enum.slice((first - 1)..(last - 1)//1) |> Enum.with_index(first),
          source >= sel_start_line and source < sel_end_line,
          reduce: graph do
        g ->
          label = Enum.at(display_lines, row - 1)
          highlight_fold_summary(g, state, label, row, x_offset, selection_color)
      end

    runs
    |> Enum.reduce(graph, fn {source, {first_row, segments, summary}}, acc_graph ->
      source_text = Map.fetch!(texts, source)

      # Selected character range on this source line, 0-based, end-exclusive.
      from = if source == sel_start_line, do: sel_start_col - 1, else: 0

      to =
        if source == sel_end_line,
          do: sel_end_col - 1,
          else: String.length(source_text)

      # A selection that runs past a folded header's end takes the hidden
      # lines, so the "… N lines" row is lit: otherwise only the line after
      # the fold looked selected, and typing removed the whole block unseen
      # (QA B-205).
      acc_graph =
        for {row, text} <- summary,
            source < sel_end_line and row >= first and row <= last,
            reduce: acc_graph do
          g -> highlight_fold_summary(g, state, text, row, x_offset, selection_color)
        end

      segments
      |> segment_source_starts(source_text)
      |> with_hanging_spaces(String.length(source_text))
      |> Enum.with_index(first_row)
      |> Enum.reduce(acc_graph, fn {{segment, seg_start, hang}, row}, g ->
        seg_len = String.length(segment)
        a = max(seg_start, from)
        # The spaces swallowed at the break hang off this row (QA B-256): a
        # selection holding only them used to paint nothing at all.
        b = min(seg_start + seg_len + hang, to)
        # A blank line inside the selection still shows a sliver.
        covered? = b > a or (seg_len == 0 and to > from)

        if covered? and row >= first and row <= last do
          {lead, width} =
            if b > seg_start + seg_len or ends_in_hanging_tab?(state, segment) do
              lead = width_before_display_col(state, segment, a - seg_start + 1)
              {lead, max(1, width_before_display_col(state, segment, b - seg_start + 1) - lead)}
            else
              {State.string_width(state, String.slice(segment, 0, a - seg_start)),
               max(1, width_between(state, segment, a - seg_start, b - seg_start))}
            end

          Primitives.rect(
            g,
            {width, line_height},
            fill: selection_color,
            translate: {x_offset + lead, row_top(state, row)},
            id: {:selection_highlight, row}
          )
        else
          g
        end
      end)
    end)
  end

  defp highlight_fold_summary(graph, state, summary, row, x_offset, selection_color) do
    label = String.trim_leading(summary)
    indent = String.slice(summary, 0, String.length(summary) - String.length(label))

    Primitives.rect(
      graph,
      {max(1, State.string_width(state, label)), State.line_height(state)},
      fill: selection_color,
      translate: {x_offset + State.string_width(state, indent), row_top(state, row)},
      id: {:selection_highlight, row}
    )
  end

  # ===== SEARCH MATCH HIGHLIGHTING =====
  #
  # Only the matches on rows inside the render window become primitives. A
  # common word in a long document has thousands of matches; drawing every
  # one (and re-wrapping its line to place it) froze the editor for seconds
  # on each keystroke in the search box. Rows outside the window get their
  # highlights when the window next advances, exactly like the text itself.
  #
  # Positions come from the cached display projection, so folds and wrapping
  # are honoured for free, and columns are mapped through the same
  # source→display rule the cursor uses (spaces consumed at a wrap boundary),
  # so a highlight on a wrapped continuation row sits under its text instead
  # of drifting one character right per boundary.
  defp render_search_matches(graph, %State{search_matches: nil}), do: graph
  defp render_search_matches(graph, %State{search_matches: []}), do: graph

  defp render_search_matches(
         graph,
         %State{search_matches: matches, search_current_index: current_idx} = state
       ) do
    x_offset = 10
    line_height = State.line_height(state)
    match_color = {:color_rgba, State.color(state, :search_match)}
    current_match_color = {:color_rgba, State.color(state, :search_current_match)}

    {display_lines, mapping} = projection(state)
    {first, last} = State.visible_display_range(state, length(display_lines))
    runs = windowed_source_runs(display_lines, mapping, first, last)
    texts = run_source_texts(state.lines, runs)

    matches
    |> Enum.with_index()
    |> Enum.filter(fn {{line, _col, _text}, _idx} -> Map.has_key?(runs, line) end)
    |> Enum.group_by(fn {{line, _col, _text}, _idx} -> line end)
    |> Enum.reduce(graph, fn {line, line_matches}, acc_graph ->
      {first_row, segments, _summary} = Map.fetch!(runs, line)
      source_text = Map.fetch!(texts, line)

      rows = segment_rows(segments, source_text, first_row)

      Enum.reduce(line_matches, acc_graph, fn {{_line, col, match_text}, idx}, g ->
        color = if idx == current_idx, do: current_match_color, else: match_color

        rows
        |> match_pieces(col - 1, String.length(match_text), first, last, state)
        |> Enum.with_index()
        |> Enum.reduce(g, fn {{x, width, row}, piece}, g ->
          Primitives.rect(
            g,
            {max(1, width), line_height},
            fill: color,
            # Search paint belongs behind the glyph body, not against the
            # row's cap line. The font baseline leaves a little more air
            # below than above, so compensate visually rather than drawing a
            # mathematically centred block that reads too high.
            translate: {x_offset + x, (row - 1) * line_height + @multiline_row_y_offset + 2},
            # A match's first piece keeps the match's own id.
            id: if(piece == 0, do: {:search_match, idx}, else: {:search_match, idx, piece})
          )
        end)
      end)
    end)
  end

  # {x, width, display_row} for each row of the window a match covers. A match
  # the wrap breaks is painted row by row, like a selection, spaces hanging at
  # the break included: one rect of the whole match's width ran off the end
  # of its first row and left the rest of it, on the next row, unlit (QA
  # B-260). An empty match (a regex like `^`) is a sliver at its column.
  defp match_pieces([{_, first_row} | _] = rows, from, 0, first, last, state) do
    starts = Enum.map(rows, fn {{segment, seg_start, _hang}, _row} -> {segment, seg_start} end)
    {row_offset, x} = locate_in_segments(starts, from + 1, state)
    row = first_row + row_offset
    if row >= first and row <= last, do: [{x, 1, row}], else: []
  end

  defp match_pieces(rows, from, length, first, last, state) do
    for {{segment, seg_start, hang}, row} <- rows,
        row >= first and row <= last,
        a = max(seg_start, from),
        b = min(seg_start + String.length(segment) + hang, from + length),
        a < b do
      if b > seg_start + String.length(segment) or ends_in_hanging_tab?(state, segment) do
        lead = width_before_display_col(state, segment, a - seg_start + 1)
        {lead, width_before_display_col(state, segment, b - seg_start + 1) - lead, row}
      else
        {State.string_width(state, String.slice(segment, 0, a - seg_start)),
         width_between(state, segment, a - seg_start, b - seg_start), row}
      end
    end
  end

  # Source lines with at least one display row inside first..last, as
  # %{source_line => {first_display_row, [segment_text], [{row, summary_text}]}}.
  # The segments are the line's own text; a folded header's "… N lines" row is
  # kept apart, because it is no text of the source line. Walks the projection
  # once, in step with its mapping, and stops after the run that covers `last`.
  defp windowed_source_runs(display_lines, mapping, first, last) do
    collect_runs(display_lines, mapping, 1, first, last, nil, %{})
  end

  defp collect_runs([text | texts], [{source, kind} | rest], row, first, last, run, acc) do
    cond do
      kind == :first and row > last ->
        flush_run(run, first, acc)

      kind == :first ->
        acc = flush_run(run, first, acc)
        collect_runs(texts, rest, row + 1, first, last, {source, row, [text], []}, acc)

      kind == :wrap ->
        {^source, start, segments, summary} = run
        run = {source, start, [text | segments], summary}
        collect_runs(texts, rest, row + 1, first, last, run, acc)

      kind == :fold_summary ->
        {^source, start, segments, summary} = run
        run = {source, start, segments, [{row, text} | summary]}
        collect_runs(texts, rest, row + 1, first, last, run, acc)

      # In no line's run, but a row all the same.
      kind in [:filler, :collapsed] ->
        collect_runs(texts, rest, row + 1, first, last, run, acc)
    end
  end

  defp collect_runs([], [], _row, first, _last, run, acc), do: flush_run(run, first, acc)

  # The text of each source line in `runs`, from one walk of the document.
  # `Enum.at` per drawn row walked it again for every row: ~0.8 ms a row
  # near the end of a 100,000-line file, a third of a drag tick (QA B-352).
  defp run_source_texts(_lines, runs) when map_size(runs) == 0, do: %{}

  defp run_source_texts(lines, runs) do
    {low, high} = runs |> Map.keys() |> Enum.min_max()

    lines
    |> Enum.slice((low - 1)..(high - 1)//1)
    |> Enum.with_index(low)
    |> Enum.filter(fn {_text, source} -> Map.has_key?(runs, source) end)
    |> Map.new(fn {text, source} -> {source, text} end)
  end

  defp flush_run(nil, _first, acc), do: acc

  defp flush_run({source, start, segments, summary}, first, acc) do
    if start + length(segments) + length(summary) - 1 >= first,
      do: Map.put(acc, source, {start, Enum.reverse(segments), Enum.reverse(summary)}),
      else: acc
  end

  # [{segment_text, source_start_index}] — where in the SOURCE line (0-based
  # grapheme index) each display segment begins. Word wrap consumes the spaces
  # at a boundary, so consecutive segments are not simply adjacent.
  defp segment_source_starts(segments, source_text) do
    graphemes = String.graphemes(source_text)

    {starts, _consumed, _had_previous} =
      Enum.reduce(segments, {[], 0, false}, fn segment, {acc, consumed, had_previous?} ->
        skipped =
          if had_previous? do
            graphemes |> Enum.drop(consumed) |> Enum.take_while(&(&1 == " ")) |> length()
          else
            0
          end

        start = consumed + skipped
        {[{segment, start} | acc], start + String.length(segment), true}
      end)

    Enum.reverse(starts)
  end

  # {segment_index, x_pixels} for a 1-based source column: the last segment
  # starting at or before it (the first segment always starts at 0).
  defp locate_in_segments(starts, col, state) do
    char_idx = col - 1

    {segment, start, index} =
      starts
      |> Enum.with_index()
      |> Enum.reduce({"", 0, 0}, fn {{segment, seg_start}, i}, chosen ->
        if seg_start <= char_idx, do: {segment, seg_start, i}, else: chosen
      end)

    within = min(max(char_idx - start, 0), String.length(segment))
    {index, State.string_width(state, String.slice(segment, 0, within))}
  end

  # Render scrollbars inside the main group (for z-order)
  defp render_scrollbars_inner(
         graph,
         %State{
           scroll: scroll,
           frame: frame,
           show_line_numbers: show_ln,
           line_number_width: ln_width
         } = _state
       ) do
    alias Widgex.Structs.Dimensions

    gutter_offset = if show_ln, do: ln_width, else: 0
    content_width = frame.size.width - gutter_offset
    {frame_height} = {frame.size.height}

    {frame_width, _} = frame.size.box

    # Render scrollbars directly (not via ScrollRenderer) for debugging
    # Vertical scrollbar on the right edge of content area
    if Widgex.Scroll.ScrollState.scrollable_y?(scroll) do
      scrollbar_width = 12
      scrollbar_padding = 4

      # Position at right edge of FULL frame (not content area)
      track_x = frame_width - scrollbar_width - scrollbar_padding
      track_height = frame_height - scrollbar_padding * 2

      # Calculate thumb position and size
      {thumb_y_ratio, thumb_height_ratio} = Widgex.Scroll.ScrollState.scrollbar_thumb(scroll, :y)
      scale = track_height / scroll.viewport_height
      # Minimum thumb size
      thumb_height = max(thumb_height_ratio * scale, 20)
      thumb_y = thumb_y_ratio * scale

      # DEBUG: Try hardcoded position at bottom-right corner
      # If this appears at top-left, there's a coordinate transform issue
      # Should be 500px from left
      test_x = 500
      # Should be 500px from top
      test_y = 500

      graph
      # Track - put at hardcoded position to debug
      |> Primitives.rrect({scrollbar_width, 200, 4},
        id: :scrollbar_y_track,
        fill: {255, 0, 0, 128},
        translate: {test_x, test_y}
      )
      # Thumb
      |> Primitives.rrect({scrollbar_width, thumb_height, 4},
        id: :scrollbar_y_thumb,
        fill: {255, 0, 0, 255},
        translate: {test_x, test_y + 10}
      )
      # Add horizontal scrollbar if needed
      |> maybe_render_horizontal_scrollbar(
        scroll,
        frame_width,
        frame_height,
        gutter_offset,
        scrollbar_width,
        scrollbar_padding
      )
    else
      graph
      |> maybe_render_horizontal_scrollbar(
        scroll,
        frame_width,
        frame_height,
        gutter_offset,
        12,
        4
      )
    end
  end

  defp maybe_render_horizontal_scrollbar(
         graph,
         scroll,
         frame_width,
         frame_height,
         gutter_offset,
         scrollbar_width,
         scrollbar_padding
       ) do
    if Widgex.Scroll.ScrollState.scrollable_x?(scroll) do
      # Horizontal scrollbar at bottom, starting after gutter
      track_width = frame_width - gutter_offset - scrollbar_padding * 2
      # If vertical scrollbar exists, reduce width
      track_width =
        if Widgex.Scroll.ScrollState.scrollable_y?(scroll) do
          track_width - scrollbar_width - scrollbar_padding
        else
          track_width
        end

      track_y = frame_height - scrollbar_width - scrollbar_padding
      track_x = gutter_offset + scrollbar_padding

      # Calculate thumb
      {thumb_x_ratio, thumb_width_ratio} = Widgex.Scroll.ScrollState.scrollbar_thumb(scroll, :x)
      scale = track_width / scroll.viewport_width
      thumb_width = max(thumb_width_ratio * scale, 20)
      thumb_x = thumb_x_ratio * scale

      graph
      # Track
      |> Primitives.rrect({track_width, scrollbar_width, 4},
        id: :scrollbar_x_track,
        # Blue for horizontal
        fill: {0, 0, 255, 128},
        translate: {track_x, track_y}
      )
      # Thumb
      |> Primitives.rrect({thumb_width, scrollbar_width, 4},
        id: :scrollbar_x_thumb,
        fill: {0, 0, 255, 255},
        translate: {track_x + thumb_x, track_y}
      )
    else
      graph
    end
  end

  # Render scrollbars using ScrollRenderer (original, kept for reference)
  defp render_scrollbars(
         graph,
         %State{
           scroll: scroll,
           frame: frame,
           show_line_numbers: show_ln,
           line_number_width: ln_width
         } = _state
       ) do
    alias Widgex.Scroll.ScrollRenderer
    alias Widgex.Structs.Dimensions

    # Calculate content frame (text area only, excluding gutter)
    # IMPORTANT: Must create a proper Dimensions struct so .box is correct
    gutter_offset = if show_ln, do: ln_width, else: 0
    content_width = frame.size.width - gutter_offset
    content_frame = %{frame | size: Dimensions.new({content_width, frame.size.height})}

    # Render scrollbars in a group translated by gutter offset
    graph
    |> Scenic.Primitives.group(
      fn g ->
        ScrollRenderer.render_scrollbars(g, scroll, content_frame)
      end,
      id: :scrollbars_group,
      translate: {gutter_offset, 0}
    )
  end

  # ===== UPDATE HELPERS =====

  defp update_border_if_changed(graph, %State{focused: old_focused}, %State{
         focused: new_focused,
         colors: colors
       })
       when old_focused != new_focused do
    border_color = if new_focused, do: colors.focused_border, else: colors.border

    graph
    |> Graph.modify(:border, fn primitive ->
      Primitives.update_opts(primitive, stroke: {1, border_color})
    end)
  end

  defp update_border_if_changed(graph, _old_state, _new_state), do: graph

  # Update gutter scroll position (vertical only)
  defp update_gutter_scroll(graph, %State{scroll: old_scroll, show_line_numbers: true}, %State{
         scroll: new_scroll,
         show_line_numbers: true
       })
       when old_scroll.offset_y != new_scroll.offset_y do
    try do
      Graph.modify(graph, :gutter_content, fn primitive ->
        Scenic.Primitive.put_style(primitive, :translate, {0, -new_scroll.offset_y})
      end)
    rescue
      _ -> graph
    end
  end

  defp update_gutter_scroll(graph, _old_state, _new_state), do: graph

  # Compare windows using scroll offset and frame geometry ONLY.
  #
  # Never call wrap_lines here: this runs on every render, and re-wrapping the
  # whole document per render stalls the component badly enough that scroll
  # input stops being serviced. The line count only clamps the window's end,
  # which is not needed to detect that the window moved.
  defp visible_window_changed?(old_state, new_state) do
    old_state.render_window != new_state.render_window
  end

  defp translate_content_scroll(graph, %State{scroll: old_scroll}, %State{scroll: new_scroll})
       when old_scroll.offset_x != new_scroll.offset_x or
              old_scroll.offset_y != new_scroll.offset_y do
    # No rescue here: if :text_content can't be modified the view silently
    # stops following the scroll state (the "state scrolls, pixels don't"
    # bug class) — crash loudly instead so the cause is visible.
    Graph.modify(graph, :text_content, fn primitive ->
      Scenic.Primitive.put_style(
        primitive,
        :translate,
        {-new_scroll.offset_x, -new_scroll.offset_y}
      )
    end)
  end

  defp translate_content_scroll(graph, _old_state, _new_state), do: graph

  # Rebuild the entire content area when line count increases
  # This is needed because we can't add new primitives to existing groups
  defp rebuild_content_area(
         graph,
         %State{show_line_numbers: true, line_number_width: gutter_width} = state
       ) do
    content_width = state.frame.size.width - gutter_width

    graph
    |> Graph.delete(:content_group)
    |> render_text_content_area(state, gutter_width, content_width)
  end

  defp rebuild_content_area(graph, %State{show_line_numbers: false} = state) do
    graph
    |> Graph.delete(:content_group)
    |> render_text_content_area(state, 0, state.frame.size.width)
  end

  # Rebuild the gutter when line count increases
  defp rebuild_gutter(
         graph,
         %State{show_line_numbers: true, line_number_width: gutter_width} = state
       ) do
    graph
    |> Graph.delete(:gutter_group)
    |> render_line_number_gutter(state, gutter_width)
  end

  defp rebuild_gutter(graph, %State{show_line_numbers: false}), do: graph

  # The text primitives in the rendered window, after an edit that kept the
  # number of display rows (see lines_need_rebuild?/2). Lines outside the
  # window have no primitive and need none: they are drawn from the current
  # state when the window next moves.
  defp update_lines_if_changed(graph, %State{lines: lines}, %State{lines: lines}), do: graph

  defp update_lines_if_changed(graph, _old_state, new_state) do
    display_lines = wrap_lines(new_state)
    {first, last} = State.visible_display_range(new_state, length(display_lines))
    update_visible_line_primitives(graph, new_state, display_lines, first, last)
  end

  # The placeholder REPLACES the text primitives rather than sitting beside
  # them, so appearing or disappearing changes which primitives exist, and
  # needs a rebuild. Typing the first character into an empty field keeps its
  # line count at one, and editing the {:text_line, 1} that had never been
  # drawn left the placeholder on screen and the text invisible.
  defp placeholder_visible?(%State{} = state),
    do: placeholder_showing?(state, wrap_lines(state))

  defp highlighting_active?(%State{highlights: highlights, highlight_styles: styles}) do
    is_map(highlights) and map_size(highlights) > 0 and is_map(styles) and map_size(styles) > 0
  end

  defp update_visible_line_primitives(graph, %State{} = state, display_lines, first, last) do
    # text_padding
    x_offset = 10
    line_height = State.line_height(state)
    frame_height = state.frame.size.height

    display_lines
    |> Enum.slice(first - 1, max(last - first + 1, 0))
    |> Enum.with_index(first)
    |> Enum.reduce(graph, fn {line_text, line_num}, g ->
      {indent_width, content} = State.expand_tabs_with_indent(state, line_text)
      line_x = x_offset + indent_width

      y_pos =
        case state.mode do
          :single_line -> frame_height / 2 + 2
          _ -> (line_num - 1) * line_height + line_height
        end

      try do
        Graph.modify(g, {:text_line, line_num}, fn primitive ->
          primitive
          |> Scenic.Primitive.put(content)
          |> Scenic.Primitive.put_style(:translate, {line_x, y_pos})
        end)
      rescue
        _ -> g
      end
    end)
  end

  defp update_semantic_if_changed(graph, old_state, new_state) do
    if semantic_changed?(old_state, new_state) do
      semantic = semantic_metadata(new_state)

      # No rescue: a swallowed modify failure here leaves the semantic table
      # frozen at stale values while the visible state moves on — the
      # "cursor moved on screen but tests read the old position" bug class.
      Graph.modify(graph, :semantic_content, fn primitive ->
        primitive =
          if old_state.lines != new_state.lines,
            do: Scenic.Primitive.put(primitive, semantic_text(new_state)),
            else: primitive

        Scenic.Primitive.put_style(primitive, :semantic, semantic)
      end)
    else
      graph
    end
  end

  defp semantic_changed?(old_state, new_state) do
    # The published frame is part of the semantic payload (consumers derive
    # coordinates from it), so a frame change alone must refresh it —
    # otherwise a resize/layout shift leaves stale geometry on record and
    # anything computing positions from it is off by the delta.
    old_state.lines != new_state.lines or
      old_state.cursor != new_state.cursor or
      old_state.selection != new_state.selection or
      old_state.editable != new_state.editable or
      old_state.mode != new_state.mode or
      old_state.frame != new_state.frame or
      scroll_changed?(old_state.scroll, new_state.scroll)
  end

  defp scroll_changed?(nil, nil), do: false
  defp scroll_changed?(nil, _), do: true
  defp scroll_changed?(_, nil), do: true

  defp scroll_changed?(old, new) do
    old.offset_x != new.offset_x or old.offset_y != new.offset_y
  end

  defp update_matching_braces_if_changed(graph, old_state, new_state) do
    if old_state.cursor != new_state.cursor or old_state.lines != new_state.lines or
         old_state.show_matching_brace != new_state.show_matching_brace do
      geometries = matching_brace_geometries(new_state, 10, State.line_height(new_state))

      Enum.reduce([:matching_brace_current, :matching_brace_partner], graph, fn id, acc ->
        {size, translate, hidden?} =
          Map.get(geometries, id, {{1, State.line_height(new_state)}, {0, 0}, true})

        Graph.modify(acc, id, fn primitive ->
          primitive
          |> Scenic.Primitive.put(size)
          |> Primitives.update_opts(translate: translate, hidden: hidden?)
        end)
      end)
    else
      graph
    end
  end

  defp update_cursor_guides_if_changed(graph, old_state, new_state) do
    # Guides live in the translated content group, so scrolling moves them
    # automatically. Recomputing their source-to-display position here made a
    # wrapped wheel event walk the document before the cursor on every tick.
    if old_state.cursor != new_state.cursor do
      {x, y} = cursor_guide_position(new_state, 10, State.line_height(new_state))

      graph
      |> Graph.modify(:current_line_highlight, fn primitive ->
        Primitives.update_opts(primitive, translate: {0, y})
      end)
      |> Graph.modify(:current_column_highlight, fn primitive ->
        Primitives.update_opts(primitive, translate: {x, 0})
      end)
    else
      graph
    end
  end

  defp update_cursor_if_changed(
         graph,
         %State{cursor: old_cursor},
         %State{cursor: new_cursor} = new_state
       )
       when old_cursor != new_cursor do
    x_offset = 10
    line_height = State.line_height(new_state)
    frame_height = new_state.frame.size.height

    # Get cursor position in display line coordinates
    {display_line, display_col} = source_to_display_cursor(new_state, new_cursor)

    display_lines = wrap_lines(new_state)
    current_line = Enum.at(display_lines, display_line - 1, "")
    cursor_x = x_offset + width_before_display_col(new_state, current_line, display_col)

    # For single-line mode, center cursor vertically (text uses text_base: :middle)
    # For multi-line, use standard line-based positioning
    cursor_y =
      case new_state.mode do
        :single_line ->
          # Text is centered at frame_height/2 + 2 with text_base: :middle
          # Cursor needs no extra adjustment
          frame_height / 2 - line_height / 2

        _ ->
          # Standard multi-line: position at line top + small offset
          (display_line - 1) * line_height + @multiline_row_y_offset
      end

    should_show_cursor = new_state.focused and new_state.cursor_visible

    graph
    |> Graph.modify(:cursor, fn primitive ->
      Primitives.update_opts(primitive,
        translate: {cursor_x, cursor_y},
        hidden: !should_show_cursor
      )
    end)
  end

  defp update_cursor_if_changed(graph, _old_state, _new_state), do: graph

  defp semantic_metadata(%State{
         id: id,
         editable: editable,
         mode: mode,
         cursor: cursor,
         selection: selection,
         scroll: scroll,
         frame: frame
       }) do
    %{
      type: if(mode == :multi_line, do: :text_buffer, else: :text_field),
      field_id: id,
      editable: editable,
      multiline: mode == :multi_line,
      role: if(mode == :multi_line, do: :textbox, else: :textfield),
      # The component's actual frame in parent coords. Tests must derive
      # click coordinates from THIS, not from the configured window size —
      # the WM may grant a smaller window and the layout reflows to match.
      frame: %{x: frame.pin.x, y: frame.pin.y, width: frame.size.width, height: frame.size.height}
    }
    |> maybe_put(:cursor_position, cursor)
    |> maybe_put(:selection, selection_to_map(selection))
    |> maybe_put(:scroll, scroll_to_map(scroll))
  end

  defp scroll_to_map(nil), do: nil

  defp scroll_to_map(%{
         offset_x: ox,
         offset_y: oy,
         viewport_width: vw,
         viewport_height: vh,
         content_width: cw,
         content_height: ch
       }) do
    %{
      offset_x: ox,
      offset_y: oy,
      viewport_width: vw,
      viewport_height: vh,
      content_width: cw,
      content_height: ch
    }
  end

  defp scroll_to_map(_), do: nil

  defp selection_to_map(nil), do: nil
  defp selection_to_map({{sl, sc}, {el, ec}}), do: %{start: {sl, sc}, end: {el, ec}}
  defp selection_to_map({start_pos, end_pos}), do: %{start: start_pos, end: end_pos}
  # Handle case where selection is already a map (from buffer state)
  defp selection_to_map(%{start: start_pos, end: end_pos}), do: %{start: start_pos, end: end_pos}

  defp maybe_put(metadata, _key, nil), do: metadata
  defp maybe_put(metadata, key, value), do: Map.put(metadata, key, value)

  # Update scrollbar thumb positions without moving them to wrong Y coordinate
  defp update_scrollbar_thumbs(graph, old_scroll, new_scroll, state) do
    alias Widgex.Scroll.ScrollState

    frame = state.frame
    show_ln = state.show_line_numbers
    ln_width = state.line_number_width
    scrollbar_width = 10
    scrollbar_padding = 2

    gutter_offset = if show_ln, do: ln_width, else: 0
    content_width = frame.size.width - gutter_offset
    frame_height = frame.size.height

    graph
    |> update_h_scrollbar_thumb(
      old_scroll,
      new_scroll,
      content_width,
      frame_height,
      scrollbar_width,
      scrollbar_padding
    )
    |> update_v_scrollbar_thumb(
      old_scroll,
      new_scroll,
      content_width,
      frame_height,
      scrollbar_width,
      scrollbar_padding
    )
  end

  defp update_h_scrollbar_thumb(
         graph,
         old_scroll,
         new_scroll,
         content_width,
         frame_height,
         scrollbar_width,
         scrollbar_padding
       ) do
    alias Widgex.Scroll.ScrollState

    if ScrollState.scrollable_x?(new_scroll) do
      track_x = scrollbar_padding
      track_y = frame_height - scrollbar_width - scrollbar_padding
      track_width = content_width - scrollbar_padding * 2

      track_width =
        if ScrollState.scrollable_y?(new_scroll) do
          track_width - scrollbar_width - scrollbar_padding
        else
          track_width
        end

      {new_thumb_x_ratio, _} = ScrollState.scrollbar_thumb(new_scroll, :x)
      scale = track_width / new_scroll.viewport_width
      new_thumb_x = new_thumb_x_ratio * scale

      try do
        Graph.modify(graph, :scrollbar_x_thumb, fn primitive ->
          Scenic.Primitive.put_style(primitive, :translate, {track_x + new_thumb_x, track_y})
        end)
      rescue
        _ -> graph
      end
    else
      graph
    end
  end

  defp update_v_scrollbar_thumb(
         graph,
         old_scroll,
         new_scroll,
         content_width,
         frame_height,
         scrollbar_width,
         scrollbar_padding
       ) do
    alias Widgex.Scroll.ScrollState

    if ScrollState.scrollable_y?(new_scroll) do
      track_x = content_width - scrollbar_width - scrollbar_padding
      track_height = frame_height - scrollbar_padding * 2

      track_height =
        if ScrollState.scrollable_x?(new_scroll) do
          track_height - scrollbar_width - scrollbar_padding
        else
          track_height
        end

      {new_thumb_y_ratio, _} = ScrollState.scrollbar_thumb(new_scroll, :y)
      scale = track_height / new_scroll.viewport_height
      new_thumb_y = new_thumb_y_ratio * scale

      try do
        Graph.modify(graph, :scrollbar_y_thumb, fn primitive ->
          Scenic.Primitive.put_style(
            primitive,
            :translate,
            {track_x, scrollbar_padding + new_thumb_y}
          )
        end)
      rescue
        _ -> graph
      end
    else
      graph
    end
  end

  # ===== LINE WRAPPING HELPERS =====

  defp wrap_lines(%State{} = state), do: state |> projection() |> elem(0)

  # Calculate the available width for text content
  # Note: scroll.viewport_width already excludes gutter (set from content_frame in State.new)
  # Subtract 40 for: text padding (20) + scrollbar (12) + buffer (8)
  # This must match the calculation in State.new and Reducer for consistent wrapping
  defp content_area_width(%State{scroll: scroll}) do
    scroll.viewport_width - 40
  end

  # How far into a display row a caret at `display_col` sits. A column past
  # the row's text is among the spaces word wrap swallowed at the row's break
  # (QA B-256): they hang off the row's end, measured as spaces, and stop at
  # the wrap width so a long run of them cannot carry the caret out of the
  # pane (wrapped text never scrolls sideways). The tabs that end a row hang
  # the same way (QA B-325) and stop at the wrap width too.
  defp width_before_display_col(%State{} = state, display_text, display_col) do
    hang = display_col - 1 - String.length(display_text)

    cond do
      hang > 0 and state.wrap_mode != :none ->
        padded = State.string_width(state, display_text <> String.duplicate(" ", hang))
        min(padded, max(content_area_width(state), State.string_width(state, display_text)))

      state.wrap_mode != :none and String.ends_with?(display_text, "\t") ->
        width = State.string_width(state, String.slice(display_text, 0, max(0, display_col - 1)))
        visible = State.string_width(state, String.trim_trailing(display_text, "\t"))
        min(width, max(content_area_width(state), visible))

      true ->
        State.string_width(state, String.slice(display_text, 0, max(0, display_col - 1)))
    end
  end

  # A wrapped row's trailing tab hangs off it and stops at the wrap width, so a
  # band over it is measured as a caret is: `width_between/4` took it to its
  # next stop and painted the band to the window's edge (QA B-327).
  defp ends_in_hanging_tab?(%State{wrap_mode: mode}, segment),
    do: mode != :none and String.ends_with?(segment, "\t")

  # How wide a row's graphemes from..to (0-based, end-exclusive) are drawn. A
  # tab reaches the next stop of the ROW: measured alone, a slice's tab went
  # to the slice's own next stop, and a band over a mid-line tab was painted
  # too wide (QA B-261). Without a tab the slice alone is enough.
  defp width_between(%State{} = state, text, from, to) do
    slice = String.slice(text, from, to - from)

    if String.contains?(slice, "\t"),
      do:
        State.string_width(state, String.slice(text, 0, to)) -
          State.string_width(state, String.slice(text, 0, from)),
      else: State.string_width(state, slice)
  end

  # [{segment, source_start, hang}]: `hang` counts the spaces word wrap
  # swallowed after each segment (before the next one, or at the line's end).
  defp with_hanging_spaces(starts, source_length) do
    ends = Enum.map(Enum.drop(starts, 1), &elem(&1, 1)) ++ [source_length]

    Enum.zip_with(starts, ends, fn {segment, start}, next ->
      {segment, start, max(next - start - String.length(segment), 0)}
    end)
  end

  defp build_display_projection(%State{} = state) do
    {lines, mapping, _memo} = build_display_projection_with_memo(state)
    {lines, mapping}
  end

  # Wrapping is memoised per line TEXT under the current layout (mode, width,
  # font, tabs). An edit changes one line, but the projection is rebuilt whole;
  # without the memo every keystroke in a large wrapped document re-measured
  # every paragraph — twice, once for content size and once for the render.
  # The memo is rebuilt from what was just projected, so it never outgrows
  # the document.
  defp build_display_projection_with_memo(%State{} = state) do
    max_width = content_area_width(state)
    after_last = length(state.lines) + 1
    layout_key = {state.wrap_mode, max_width, state.font, state.tab_width}

    previous =
      case state.wrap_memo do
        {^layout_key, memo} -> memo
        _ -> %{}
      end

    fill = Decorations.fill(state.decorations)

    {lines, mapping, memo} =
      Enum.reduce(visible_source_lines(state), {[], [], %{}}, fn
        {source_num, kind, text}, {line_acc, mapping_acc, memo_acc} ->
          {line_acc, mapping_acc} =
            case fill do
              %{^source_num => rows} when kind in [:first, :collapsed] ->
                push_filler(line_acc, mapping_acc, source_num, rows)

              _ ->
                {line_acc, mapping_acc}
            end

          wrapped =
            case previous do
              %{^text => wrapped} -> wrapped
              _ -> wrap_for_mode(text, max_width, state)
            end

          {Enum.reverse(wrapped, line_acc), map_rows(wrapped, source_num, kind, mapping_acc),
           Map.put(memo_acc, text, wrapped)}
      end)

    {lines, mapping} =
      case fill do
        %{^after_last => rows} ->
          # Under the last line SHOWN: the last line may be inside a fold.
          [{last_shown, _kind} | _] = mapping
          push_filler(lines, mapping, last_shown, rows)

        _ ->
          {lines, mapping}
      end

    {Enum.reverse(lines), Enum.reverse(mapping), {layout_key, memo}}
  end

  defp push_filler(lines, mapping, source, rows) do
    {List.duplicate("", rows) ++ lines, List.duplicate({source, :filler}, rows) ++ mapping}
  end

  # One mapping entry per display row, `{source_line, kind}`:
  #
  #   :first         the row a source line starts on
  #   :wrap          a continuation of the row above
  #   :fold_summary  the "… N lines" row under a folded header
  #   :filler        a blank row the decorations asked for, holding no text:
  #                  before its line's first row, or after the last line
  #   :collapsed     the row that stands for a run of lines, by its first line
  #
  # Prepended in reverse, as the rows themselves are.
  defp map_rows([_first | rest], source, :first, acc),
    do: Enum.reduce(rest, [{source, :first} | acc], fn _, acc -> [{source, :wrap} | acc] end)

  defp map_rows(rows, source, kind, acc) when kind in [:fold_summary, :collapsed],
    do: Enum.reduce(rows, acc, fn _, acc -> [{source, kind} | acc] end)

  # Convert source cursor position to display cursor position
  # When lines wrap, we need to find which display line the cursor is on
  # and what column within that display line
  @doc """
  Map a cursor from SOURCE {line, col} to DISPLAY {line, col}.

  Public because scrolling needs it too: with word wrap on, a cursor's
  display line is further down than its source line, and anything computing
  a scroll target from the source line scrolls too little (the end of a
  wrapped document becomes unreachable).
  """
  def source_to_display_cursor(%State{} = state, {source_line, source_col}) do
    {display_lines, mapping} = projection(state)

    case first_display_row(mapping, source_line) do
      nil ->
        {hiding_row(state, mapping, source_line), 1}

      first_row ->
        segments =
          display_lines
          |> Enum.drop(first_row - 1)
          |> Enum.zip(Enum.drop(mapping, first_row - 1))
          |> Enum.take_while(fn {_text, {source, kind}} ->
            source == source_line and kind in [:first, :wrap]
          end)
          |> Enum.map(&elem(&1, 0))

        source_text = Enum.at(state.lines, source_line - 1, "")
        {offset, display_col} = find_cursor_in_wrapped_lines(segments, source_col, source_text)
        {first_row + offset - 1, display_col}
    end
  end

  # Where a line that is not drawn is: on the row that stands for it. One inside
  # a fold has always been put on the first.
  defp hiding_row(state, mapping, source_line) do
    case Decorations.run_of(state.decorations, source_line) do
      nil -> 1
      first -> Enum.find_index(mapping, &(&1 == {first, :collapsed})) + 1
    end
  end

  # 1-based display row of the first row projected from `source_line`, or nil
  # when the line is hidden inside a fold.
  defp first_display_row(mapping, source_line) do
    case Enum.find_index(mapping, &(&1 == {source_line, :first})) do
      nil -> nil
      index -> index + 1
    end
  end

  @doc """
  Map a cursor from DISPLAY `{row, col}` back to SOURCE `{line, col}` — the
  inverse of `source_to_display_cursor/2`.

  Vertical movement and clicking both happen in display space: the row above
  the cursor is a *visual* row, and the X of a click is measured against the
  visual row it landed on. The cursor itself is stored — and must stay stored —
  as a source position, because that is what the buffer, undo, search and every
  other consumer speak. So every such interaction is source → display, move,
  display → source, and this is the return leg.
  """
  def display_to_source_cursor(%State{} = state, {display_row, display_col}) do
    {display_lines, mapping} = projection(state)
    row = display_row |> max(1) |> min(max(length(mapping), 1))
    row = nearest_text_row(state, row)
    source_line = display_to_source_line(state, row)
    first_row = first_display_row(mapping, source_line) || row

    # A count, not a range. On the very first row this used to be the range
    # 0..-1//1, and a negative last index counts from the END: every row of
    # the document was "before" row 1, and a click anywhere on line 1 landed
    # the cursor at the end of the line.
    segments_before = Enum.slice(display_lines, first_row - 1, max(row - first_row, 0))

    source_text = Enum.at(state.lines, source_line - 1, "")
    source_start = source_offset_after(segments_before, source_text)

    source_col =
      (source_start + display_col)
      |> max(1)
      |> min(String.length(source_text) + 1)

    {source_line, source_col}
  end

  @doc """
  The last display column a caret may take on a row: one past its text, plus
  the spaces word wrap swallowed at its break, which hang off the row's end
  (QA B-256). A row its line continues on stops one short of them all: the
  column after the last one is the next row's first. Clicks and Up/Down clamp
  to this, so they reach the caret where it is drawn (QA B-259).
  """
  def display_row_last_col(%State{} = state, display_row) do
    {display_lines, mapping} = projection(state)
    row = display_row |> max(1) |> min(max(length(mapping), 1))
    row_text = Enum.at(display_lines, row - 1, "")
    last_col = String.length(row_text) + 1

    if state.wrap_mode == :none or fold_placeholder_row?(state, row) do
      last_col
    else
      source_line = display_to_source_line(state, row)
      first_row = first_display_row(mapping, source_line) || row
      source_text = Enum.at(state.lines, source_line - 1, "")
      through_row = Enum.slice(display_lines, first_row - 1, row - first_row + 1)

      row_end =
        source_offset_after(Enum.drop(through_row, -1), source_text) + String.length(row_text)

      if Enum.at(mapping, row) == {source_line, :wrap} do
        last_col + max(source_offset_after(through_row, source_text) - row_end - 1, 0)
      else
        last_col + max(String.length(source_text) - row_end, 0)
      end
    end
  end

  @doc """
  How many display rows the document currently occupies.

  Vertical movement clamps against this rather than against the number of
  source lines, which under wrap is a different (smaller) number.
  """
  def display_row_count(%State{} = state) do
    {_display_lines, mapping} = projection(state)
    max(length(mapping), 1)
  end

  @doc """
  Whether a display row is the "… N lines" summary under a folded header. It
  maps back to the header, so a vertical move steps over it (QA B-190).
  """
  def fold_placeholder_row?(%State{} = state, display_row),
    do: row_kind(state, display_row) == :fold_summary

  @doc """
  The first of the lines a collapsed row stands for, or nil for a row that is
  something else.
  """
  def collapsed_line(%State{} = state, display_row) do
    if row_kind(state, display_row) == :collapsed, do: display_to_source_line(state, display_row)
  end

  @doc """
  What a display row is: `:first`, `:wrap`, `:fold_summary`, `:filler` or
  `:collapsed` (see `map_rows/4`), or nil past either end of the document.
  """
  def row_kind(%State{} = state, display_row) when display_row >= 1 do
    {_display_lines, mapping} = projection(state)

    case Enum.at(mapping, display_row - 1) do
      {_source, kind} -> kind
      nil -> nil
    end
  end

  def row_kind(%State{}, _display_row), do: nil

  @doc """
  The display row itself or, for a filler or collapsed row, the nearest one that
  shows text: the one below when two are as near.
  """
  def nearest_text_row(%State{} = state, display_row) do
    if row_kind(state, display_row) in [:filler, :collapsed] do
      {_display_lines, mapping} = projection(state)

      for(
        {{_source, kind}, row} when kind not in [:filler, :collapsed] <-
          Enum.with_index(mapping, 1),
        do: row
      )
      |> Enum.reverse()
      |> Enum.min_by(&abs(&1 - display_row))
    else
      display_row
    end
  end

  @doc "The text drawn on one display row — what a click's X is measured against."
  def display_row_text(%State{} = state, display_row) do
    {display_lines, _mapping} = projection(state)
    Enum.at(display_lines, display_row - 1, "")
  end

  # Where a display row starts in its source line, counted in graphemes.
  #
  # Word wrap swallows the whitespace at each boundary, so it is not simply the
  # sum of the preceding segment lengths — every boundary crossed, INCLUDING
  # the one into the row being asked about, eats its own run of spaces. The
  # same accounting find_cursor_in_wrapped_lines/6 does going the other way;
  # dropping the last adjustment puts the cursor one character out per wrap.
  defp source_offset_after(segments_before, source_text) do
    source = String.graphemes(source_text)

    consumed =
      Enum.reduce(segments_before, 0, fn segment, consumed ->
        consumed + swallowed_spaces(source, consumed, consumed > 0) + String.length(segment)
      end)

    consumed + swallowed_spaces(source, consumed, segments_before != [])
  end

  defp swallowed_spaces(_source, _offset, false), do: 0

  defp swallowed_spaces(source, offset, true),
    do: source |> Enum.drop(offset) |> Enum.take_while(&(&1 == " ")) |> length()

  @doc "Map a display row to its source line, accounting for folds and wrapping."
  def display_to_source_line(%State{} = state, display_line) do
    {_display_lines, mapping} = projection(state)

    case Enum.at(mapping, display_line - 1) || List.last(mapping) do
      {source, _kind} -> source
      nil -> 1
    end
  end

  defp visible_source_lines(%State{lines: lines, folds: folds} = state) do
    folds = folds || MapSet.new()

    ScenicWidgets.TextField.Folding.projection(lines, folds)
    |> Enum.flat_map(fn
      {line, text, 0} ->
        [{line, :first, text}]

      {line, text, count} ->
        indent = fold_summary_indent(text, state.tab_width || 2)
        summary = "… #{count} #{if count == 1, do: "line", else: "lines"}"
        [{line, :first, text}, {line, :fold_summary, indent <> summary}]
    end)
    |> collapse(Decorations.collapsed(state.decorations))
  end

  defp collapse(rows, collapsed) when map_size(collapsed) == 0, do: rows

  defp collapse(rows, collapsed) do
    rows
    |> Enum.reduce({[], 0}, fn
      {line, _kind, _text}, {shown, until} when line < until ->
        {shown, until}

      {line, :first, _text}, {shown, _until} when is_map_key(collapsed, line) ->
        %{count: count, label: label} = Map.fetch!(collapsed, line)
        {[{line, :collapsed, label} | shown], line + count}

      row, {shown, until} ->
        {[row | shown], until}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp fold_summary_indent(text, tab_width) do
    leading =
      case Regex.run(~r/^[\t ]*/, text) do
        [indent] -> indent
        _ -> ""
      end

    leading <> String.duplicate(" ", tab_width)
  end

  # Find which wrapped line segment contains the cursor and what column within it
  # Note: Word wrap consumes spaces at wrap boundaries, so we need to track that
  defp find_cursor_in_wrapped_lines(wrapped_lines, source_col, source_text) do
    # Walk through wrapped lines, tracking cumulative SOURCE character position
    # When word wrapping, a space is consumed between wrapped lines
    find_cursor_in_wrapped_lines(
      wrapped_lines,
      source_col,
      String.graphemes(source_text),
      1,
      0,
      nil
    )
  end

  # Past every row: the spaces wrap swallowed at the END of the line (QA
  # B-256). They hang off the last row, so the caret is measured from that
  # row's start. Measured from the row's end, as it was, a space typed right
  # at the wrap point drew the caret at column 2 of the row.
  defp find_cursor_in_wrapped_lines([], source_col, _source, line_num, _consumed, previous_start) do
    {max(1, line_num - 1), max(1, source_col - (previous_start || 0))}
  end

  defp find_cursor_in_wrapped_lines(
         [line | rest],
         source_col,
         source,
         line_num,
         chars_consumed,
         previous_start
       ) do
    line_length = String.length(line)

    # Account for the space that was consumed at wrap boundary
    # (when transitioning from a previous line to this one via word wrap)
    space_adjustment =
      if previous_start do
        source
        |> Enum.drop(chars_consumed)
        |> Enum.take_while(&(&1 == " "))
        |> length()
      else
        0
      end

    # Total source characters consumed after this wrapped line
    source_chars_after = chars_consumed + space_adjustment + line_length

    # Source position where this display line starts
    source_start = chars_consumed + space_adjustment

    cond do
      # Cursor is within this line
      source_col >= source_start + 1 and source_col <= source_chars_after + 1 ->
        display_col = source_col - source_start
        {line_num, display_col}

      # Cursor is after this line - continue to next
      source_col > source_chars_after ->
        find_cursor_in_wrapped_lines(
          rest,
          source_col,
          source,
          line_num + 1,
          source_chars_after,
          source_start
        )

      # Between two of the spaces swallowed at this row's break (QA B-256):
      # they hang off the end of the previous row, so every caret step among
      # them moves. This row's column 1 drew two columns in the same place.
      previous_start != nil ->
        {line_num - 1, source_col - previous_start}

      # Cursor is before this line (shouldn't happen normally)
      true ->
        {line_num, 1}
    end
  end

  # Word-based line wrapping using FontMetrics when available
  defp wrap_line(line, max_width, %State{} = state) do
    Wrapping.word(line, max_width, &State.string_width(state, &1))
  end

  # Character-based line wrapping using FontMetrics when available
  defp wrap_line_by_chars(line, max_width, %State{} = state) do
    Wrapping.character(line, max_width, &State.string_width(state, &1))
  end

  defp wrap_for_mode(line, max_width, %State{wrap_mode: :char} = state),
    do: wrap_line_by_chars(line, max_width, state)

  defp wrap_for_mode(line, _max_width, %State{wrap_mode: :none}), do: [line]

  defp wrap_for_mode(line, max_width, state), do: wrap_line(line, max_width, state)
end
