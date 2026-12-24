defmodule ScenicWidgets.RowPane.Renderer do
  @moduledoc """
  Draws a `ScenicWidgets.RowPane`.

  A primitive costs about the same to build wherever it is, so only the rows
  around the viewport have any, and of those only what changed is built again:

    * the wheel moves the group that holds the rows, until it has gone past the
      ones that are drawn;
    * the pointer, the cursor and the selection draw two rows again;
    * new rows draw the window again.

  The filter field is a component and lives through all of it.
  """

  alias Scenic.{Graph, Primitive, Primitives}
  alias ScenicWidgets.RowPane.State
  alias ScenicWidgets.{TextField, Tooltip}
  alias Widgex.Scroll.ScrollRenderer

  @radius 3

  def filter_id, do: :row_pane_filter_field

  @doc "The whole pane."
  def render(%State{} = state) do
    Graph.build()
    |> render_background(state)
    |> render_filter(state)
    |> render_header(state)
    |> render_body(state)
    |> render_tooltip(state)
  end

  @doc "The same pane after a change, its filter field left alone."
  def update(graph, %State{} = old, %State{} = new) do
    moved? = old.frame != new.frame or old.theme != new.theme or old.header != new.header

    graph
    |> then(&if(moved?, do: &1 |> update_background(new) |> update_filter(old, new), else: &1))
    |> replace(
      :row_pane_header,
      moved? or header_hover(old) != header_hover(new),
      &render_header(&1, new)
    )
    |> update_body(old, new, moved?)
    |> update_tooltip(old, new, moved?)
  end

  defp replace(graph, _id, false, _render), do: graph
  defp replace(graph, id, true, render), do: graph |> Graph.delete(id) |> render.()

  # ── Behind everything ────────────────────────────────────────────────────

  # Changed in place: drawn again they would land on top of the filter field.
  defp render_background(graph, %State{theme: theme} = state) do
    height = State.header_height(state)
    width = state.frame.size.width

    graph
    |> Primitives.rect(state.frame.size.box,
      id: :row_pane_background,
      fill: theme.background,
      input: [:cursor_button, :cursor_pos]
    )
    |> Primitives.rect({width, height},
      id: :row_pane_header_background,
      fill: theme.header_background
    )
    |> Primitives.line({{0, height}, {width, height}},
      id: :row_pane_header_rule,
      stroke: {1, theme.border},
      hidden: height == 0
    )
  end

  defp update_background(graph, %State{theme: theme} = state) do
    height = State.header_height(state)
    width = state.frame.size.width

    graph
    |> Graph.modify(
      :row_pane_background,
      &Primitives.rect(&1, state.frame.size.box, fill: theme.background)
    )
    |> Graph.modify(
      :row_pane_header_background,
      &Primitives.rect(&1, {width, height}, fill: theme.header_background)
    )
    |> Graph.modify(
      :row_pane_header_rule,
      &Primitives.line(&1, {{0, height}, {width, height}},
        stroke: {1, theme.border},
        hidden: height == 0
      )
    )
  end

  # ── The filter field ─────────────────────────────────────────────────────

  # In external mode: the pane hands it every key and click, so there is one
  # line of input and no character can arrive at the wrong one of the two.
  defp render_filter(graph, %State{header: %{filter: nil}}), do: graph

  defp render_filter(graph, %State{} = state) do
    rect = State.filter_rect(state)

    data =
      Map.merge(filter_settings(state), %{
        id: filter_id(),
        initial_text: state.filter_text,
        initial_cursor: {1, String.length(state.filter_text) + 1},
        mode: :single_line,
        input_mode: :external,
        show_line_numbers: false,
        editable: true,
        focused: state.focused and state.keys == :filter
      })

    TextField.add_to_graph(graph, data, id: filter_id(), translate: {rect.x, rect.y})
  end

  @doc "What the field takes from the pane, as its `{:update_settings, _}` takes it."
  def filter_settings(%State{theme: theme, header: %{filter: filter}} = state) do
    rect = State.filter_rect(state)
    {:ok, {Scenic.Assets.Static.Font, metrics}} = Scenic.Assets.Static.meta(theme.font)
    {r, g, b} = theme.text_selection

    %{
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {rect.w, rect.h}}),
      placeholder: filter.placeholder,
      font: %{name: theme.font, size: theme.font_size, metrics: metrics},
      colors: %{
        text: theme.text,
        placeholder: theme.dim_text,
        background: theme.field_background,
        border: theme.field_border,
        focused_border: theme.field_focus_border,
        cursor: theme.field_focus_border,
        # Drawn over the text.
        selection: {r, g, b, 160}
      }
    }
  end

  defp update_filter(graph, %State{header: %{filter: nil}}, new), do: render_filter(graph, new)

  defp update_filter(graph, _old, %State{header: %{filter: nil}}),
    do: Graph.delete(graph, filter_id())

  defp update_filter(graph, _old, new) do
    rect = State.filter_rect(new)
    Graph.modify(graph, filter_id(), &Primitive.put_transform(&1, :translate, {rect.x, rect.y}))
  end

  # ── The header ───────────────────────────────────────────────────────────

  defp header_hover(%State{hovered: {:row, _, _}}), do: nil
  defp header_hover(%State{hovered: hovered}), do: hovered

  defp render_header(graph, %State{theme: theme} = state) do
    Primitives.group(
      graph,
      fn g ->
        state |> State.header_widgets() |> Enum.reduce(g, &render_widget(&2, &1, state))
      end,
      id: :row_pane_header,
      font: theme.font
    )
  end

  defp render_widget(graph, %{id: :filter}, _state), do: graph

  defp render_widget(graph, %{id: {:line, _}, line: line} = w, %State{theme: theme} = state) do
    colour = tone(state, line.tone)
    # A text's leading spaces are not drawn: it starts after them instead.
    text = String.trim_leading(w.text)
    length = String.length(w.text)
    indent = if length > 0, do: w.w * (length - String.length(text)) / length, else: 0

    graph
    |> Primitives.text(text,
      font_size: w.font_size,
      fill: colour,
      translate: {w.x + indent, w.y + baseline(theme.row_height, w.font_size)}
    )
    |> then(fn g ->
      if line.id != nil and (line[:link?] == true or state.hovered == {:header, line.id}) do
        y = w.y + baseline(theme.row_height, w.font_size) + 2
        Primitives.line(g, {{w.x, y}, {w.x + w.w, y}}, stroke: {1, colour})
      else
        g
      end
    end)
  end

  # Drawn, not typed: a character cannot be made to sit in the middle of a box.
  defp render_widget(graph, %{id: :close} = w, %State{theme: theme} = state) do
    {cx, cy, r} = {w.x + w.w / 2, w.y + w.h / 2, w.w / 4}

    graph
    |> then(&if(state.hovered == :close, do: box(&1, w, theme.row_hover), else: &1))
    |> Primitives.line({{cx - r, cy - r}, {cx + r, cy + r}},
      stroke: {1.8, theme.text},
      cap: :round
    )
    |> Primitives.line({{cx + r, cy - r}, {cx - r, cy + r}},
      stroke: {1.8, theme.text},
      cap: :round
    )
  end

  # The one that is chosen is filled in and has a bar under it: in high contrast
  # the fills alone are too much alike.
  defp render_widget(graph, %{id: {:option, id}, option: option} = w, state) do
    %{theme: theme} = state
    size = theme.small_font_size
    hovered? = state.hovered == {:header, id}

    fill =
      cond do
        option.active? -> theme.button_active
        hovered? -> theme.row_hover
        true -> theme.button_background
      end

    label = State.clip(option.label, w.w - 4, State.advance_px(state, size))

    graph
    |> Primitives.rect({w.w, w.h}, fill: fill, translate: {w.x, w.y})
    |> Primitives.rect({w.w, w.h}, stroke: {1, theme.field_border}, translate: {w.x, w.y})
    |> centred(label, w, theme.button_text, size)
    |> then(fn g ->
      if option.active?,
        do:
          Primitives.rect(g, {w.w, 3}, fill: theme.button_text, translate: {w.x, w.y + w.h - 3}),
        else: g
    end)
  end

  # A border, a name and a chevron: it opens something.
  defp render_widget(graph, %{id: {:picker, id}, picker: picker} = w, state) do
    %{theme: theme} = state
    size = theme.small_font_size
    advance = State.advance_px(state, size)
    hovered? = state.hovered == {:header, id}
    border = if hovered?, do: theme.field_focus_border, else: theme.field_border
    caption_width = State.text_width(state, picker.caption, size) + advance
    label = State.clip(picker.label, w.w - caption_width - 8 - 18, advance)
    y = w.y + baseline(w.h, size)

    graph
    |> box(w, if(hovered?, do: theme.row_hover, else: theme.field_background))
    |> Primitives.rrect({w.w, w.h, @radius}, stroke: {1, border}, translate: {w.x, w.y})
    |> Primitives.text(picker.caption,
      font_size: size,
      fill: theme.dim_text,
      translate: {w.x + 8, y}
    )
    |> Primitives.text(label,
      font_size: size,
      fill: theme.text,
      translate: {w.x + 8 + caption_width, y}
    )
    |> triangle(w.x + w.w - 11, w.y + w.h / 2, true, theme.text)
  end

  defp render_widget(graph, %{id: {:toggle, id}, toggle: toggle} = w, state) do
    %{theme: theme} = state
    size = theme.small_font_size
    box = State.check_size(theme)
    hovered? = state.hovered == {:header, id}
    colour = if hovered?, do: theme.text, else: theme.dim_text
    rect = %{x: w.x, y: w.y + (theme.row_height - box) / 2, w: box, h: box}

    graph =
      graph
      |> Primitives.rrect({box, box, 2}, stroke: {1.2, colour}, translate: {rect.x, rect.y})
      |> check_mark(toggle.on?, rect, theme.text)

    for {line, i} <- Enum.with_index(w.lines), reduce: graph do
      g ->
        Primitives.text(g, line,
          font_size: size,
          fill: theme.text,
          translate:
            {w.x + box + 6, w.y + i * theme.row_height + baseline(theme.row_height, size)}
        )
    end
  end

  defp render_widget(graph, %{id: {:button, _}, button: %{enabled?: false} = button} = w, state),
    do: glyph(graph, button.glyph, w, state.theme.row_hover, state.theme.font_size)

  defp render_widget(graph, %{id: {:button, id}, button: button} = w, state) do
    %{theme: theme} = state

    fill =
      cond do
        button.active? -> theme.button_active
        state.hovered == {:header, id} -> theme.row_hover
        true -> theme.button_background
      end

    graph |> box(w, fill) |> glyph(button.glyph, w, theme.button_text, theme.font_size)
  end

  defp render_widget(graph, %{id: {:action, id}, action: action} = w, state) do
    %{theme: theme} = state
    hovered? = state.hovered == {:header, id}
    size = theme.font_size
    label = State.clip(action.label, w.w - 8, State.advance_px(state, size))

    if action.enabled? do
      graph
      |> box(w, if(hovered?, do: theme.button_active, else: theme.button_background))
      |> centred(label, w, tone(state, action.tone), size)
    else
      # Its place is kept, for the others not to move when it can be done again.
      # No outline: in high contrast that is louder than the button's box.
      centred(graph, label, w, theme.dim_text, size)
    end
  end

  defp box(graph, w, fill),
    do: Primitives.rrect(graph, {w.w, w.h, @radius}, fill: fill, translate: {w.x, w.y})

  defp centred(graph, text, w, fill, size) do
    Primitives.text(graph, text,
      fill: fill,
      font_size: size,
      text_align: :center,
      translate: {w.x + w.w / 2, w.y + baseline(w.h, size)}
    )
  end

  # The three a list pane wants most are in few monospaced fonts, which draw
  # an empty box for them, so these are drawn here.
  defp glyph(graph, "≡", w, fill, size) do
    {cx, cy, r} = {w.x + w.w / 2, w.y + w.h / 2, size * 0.35}

    for dy <- [-1, 0, 1], reduce: graph do
      g ->
        y = cy + dy * r * 0.75
        Primitives.line(g, {{cx - r, y}, {cx + r, y}}, stroke: {1.5, fill}, cap: :round)
    end
  end

  # One arrow up and one down: each takes the other's place.
  defp glyph(graph, "⇅", w, fill, size) do
    {cx, cy, r, d} = {w.x + w.w / 2, w.y + w.h / 2, size * 0.42, size * 0.24}

    for {x, tip} <- [{cx - d, -1}, {cx + d, 1}], reduce: graph do
      g ->
        end_y = cy + tip * r

        Primitives.path(
          g,
          [
            :begin,
            {:move_to, x, cy - tip * r},
            {:line_to, x, end_y},
            {:move_to, x - d * 0.8, end_y - tip * d},
            {:line_to, x, end_y},
            {:line_to, x + d * 0.8, end_y - tip * d}
          ],
          stroke: {1.4, fill},
          cap: :round,
          join: :round
        )
    end
  end

  defp glyph(graph, text, w, fill, _size) when text in ["▾", "▸"],
    do: triangle(graph, w.x + w.w / 2, w.y + w.h / 2, text == "▾", fill)

  defp glyph(graph, text, w, fill, size), do: centred(graph, text, w, fill, size)

  defp triangle(graph, cx, cy, open?, fill) do
    r = 3.5

    points =
      if open?,
        do: {{cx - r, cy - r / 2}, {cx + r, cy - r / 2}, {cx, cy + r}},
        else: {{cx - r / 2, cy - r}, {cx + r, cy}, {cx - r / 2, cy + r}}

    Primitives.triangle(graph, points, fill: fill)
  end

  # Where the baseline goes for text to look centred in a height.
  defp baseline(height, font_size), do: height / 2 + font_size * 0.34

  # ── The body ─────────────────────────────────────────────────────────────

  defp render_body(graph, %State{theme: theme} = state) do
    body = State.body_frame(state)

    Primitives.group(
      graph,
      fn g ->
        g
        |> ScrollRenderer.scrollable_group(
          state.scroll,
          body,
          fn rows ->
            Enum.reduce(State.visible_indexes(state), rows, &render_row(&2, &1, state))
          end,
          id: :row_pane_scroll,
          # The driver does not lift a scissor for what follows in the group: a
          # narrower one, short of the bars, would cut the bars off.
          overlay_scrollbars: true
        )
        |> ScrollRenderer.render_scrollbars(state.scroll, body,
          color: theme.scrollbar_color,
          group_id: :row_pane
        )
        |> render_empty(State.empty_layout(state), state)
      end,
      id: :row_pane_body,
      translate: {0, State.header_height(state)},
      # Set once here: every row inherits them.
      font: theme.font,
      font_size: theme.font_size
    )
  end

  defp update_body(graph, old, new, moved?) do
    if moved? or body_signature(old) != body_signature(new) do
      graph |> Graph.delete(:row_pane_body) |> render_body(new)
    else
      graph
      |> ScrollRenderer.update_scroll_transform(:row_pane_scroll, old.scroll, new.scroll)
      |> ScrollRenderer.update_scrollbars(old.scroll, new.scroll, State.body_frame(new),
        color: new.theme.scrollbar_color,
        group_id: :row_pane
      )
      |> update_rows(old, new)
    end
  end

  defp body_signature(%State{} = state) do
    {state.rows_version, state.busy?, State.visible_window(state), state.empty,
     if(state.rows == {}, do: header_hover(state))}
  end

  # Rows do not overlap, so a row can be taken out and put back last.
  defp update_rows(graph, old, new) do
    drawn = State.visible_indexes(new)

    [old, new]
    |> Enum.flat_map(&marked_rows/1)
    |> Enum.uniq()
    |> Enum.filter(&(&1 in drawn and look(old, &1) != look(new, &1)))
    |> Enum.reduce(graph, fn index, g ->
      g
      |> Graph.delete({:row_pane_row, index})
      |> Graph.add_to(:row_pane_scroll, &render_row(&1, index, new))
    end)
  end

  defp marked_rows(%State{} = state) do
    hovered = with {:row, index, _part} <- state.hovered, do: index
    Enum.filter([hovered, state.cursor, state.index[state.selected_id]], &is_integer/1)
  end

  # What a row's looks depend on, besides the row.
  defp look(%State{} = state, index) do
    hovered = if match?({:row, ^index, _}, state.hovered), do: state.hovered

    {hovered, State.cursor_shown?(state, index),
     State.row_at(state, index).id == state.selected_id}
  end

  defp render_row(graph, index, %State{theme: theme} = state) do
    layout = State.row_layout(state, index)
    height = State.row_height(state)

    Primitives.group(
      graph,
      fn g ->
        g
        |> row_background(index, layout.row, height, state)
        |> row_check(layout, state)
        |> row_triangle(layout, state)
        |> row_marker(layout, state)
        |> row_badge(layout, state)
        |> Primitives.text(layout.label,
          fill: label_colour(layout.row, state),
          translate: {layout.label_x, baseline(theme.row_height, theme.font_size)}
        )
        |> row_strike(layout, state)
        |> row_sublabel(layout, state)
        |> row_right(layout, index, state)
      end,
      id: {:row_pane_row, index},
      translate: {0, index * height}
    )
  end

  defp row_background(graph, index, row, height, %State{theme: theme} = state) do
    selected? = row.id == state.selected_id
    hovered? = match?({:row, ^index, _}, state.hovered)
    width = state.frame.size.width

    graph =
      cond do
        selected? -> Primitives.rect(graph, {width, height}, fill: theme.row_selected)
        hovered? -> Primitives.rect(graph, {width, height}, fill: theme.row_hover)
        true -> graph
      end

    if State.cursor_shown?(state, index),
      do:
        Primitives.rect(graph, {width - 2, height - 2},
          stroke: {1, theme.row_cursor},
          translate: {1, 1}
        ),
      else: graph
  end

  defp row_check(graph, %{check: nil}, _state), do: graph

  defp row_check(graph, %{check: rect, row: row}, %State{theme: theme} = state) do
    colour = fade(theme.dim_text, state)

    graph
    |> Primitives.rrect({rect.w, rect.h, 2},
      stroke: {1.2, colour},
      translate: {rect.x, rect.y}
    )
    |> check_mark(row.check, rect, fade(theme.text, state))
  end

  defp check_mark(graph, false, _rect, _colour), do: graph

  defp check_mark(graph, true, %{x: x, y: y, w: w}, colour) do
    Primitives.path(
      graph,
      [
        :begin,
        {:move_to, x + w * 0.22, y + w * 0.52},
        {:line_to, x + w * 0.42, y + w * 0.74},
        {:line_to, x + w * 0.8, y + w * 0.26}
      ],
      stroke: {1.8, colour},
      cap: :round,
      join: :round
    )
  end

  defp check_mark(graph, :mixed, %{x: x, y: y, w: w}, colour) do
    Primitives.line(graph, {{x + w * 0.25, y + w / 2}, {x + w * 0.75, y + w / 2}},
      stroke: {1.8, colour}
    )
  end

  defp row_triangle(graph, %{toggle: nil}, _state), do: graph

  defp row_triangle(graph, %{toggle: toggle, row: row}, %State{theme: theme} = state) do
    colour = fade(theme.dim_text, state)
    triangle(graph, toggle.x + 4, toggle.h / 2, row.expanded?, colour)
  end

  defp row_marker(graph, %{row: %{marker: nil}}, _state), do: graph

  defp row_marker(graph, layout, %State{theme: theme} = state) do
    Primitives.circle(graph, 2.5,
      fill: fade(theme.marker, state),
      translate: {layout.marker_x, theme.row_height / 2}
    )
  end

  defp row_badge(graph, %{row: %{badge: nil}}, _state), do: graph

  defp row_badge(graph, %{row: %{badge: badge}} = layout, %State{theme: theme} = state) do
    Primitives.text(graph, badge.text,
      fill: state |> tone(badge.tone) |> fade(state),
      translate: {layout.badge_x, baseline(theme.row_height, theme.font_size)}
    )
  end

  defp label_colour(%{kind: :note}, state), do: fade(state.theme.dim_text, state)
  defp label_colour(%{struck?: true}, state), do: fade(state.theme.dim_text, state)
  defp label_colour(%{kind: :branch}, state), do: fade(state.theme.heading, state)
  defp label_colour(%{kind: :leaf}, state), do: fade(state.theme.text, state)

  defp row_strike(graph, %{row: %{struck?: false}}, _state), do: graph

  defp row_strike(graph, layout, %State{theme: theme} = state) do
    y = theme.row_height / 2

    Primitives.line(graph, {{layout.label_x, y}, {layout.label_x + layout.label_width, y}},
      stroke: {1, fade(theme.dim_text, state)}
    )
  end

  defp row_sublabel(graph, %{sublabel: nil}, _state), do: graph

  defp row_sublabel(graph, layout, %State{theme: theme} = state) do
    Primitives.text(graph, layout.sublabel,
      fill: fade(theme.dim_text, state),
      font_size: theme.small_font_size,
      translate: {layout.label_x, theme.row_height + theme.small_font_size}
    )
  end

  defp row_right(graph, layout, index, state) do
    graph
    |> then(&if(layout.actions_shown?, do: row_actions(&1, layout, index, state), else: &1))
    |> then(
      &if(state.always? or not layout.actions_shown?,
        do: row_trailing(&1, layout, state),
        else: &1
      )
    )
  end

  # Quiet until the row is looked at, where they are there all the time: a
  # column of filled boxes would be the loudest thing in the list.
  defp row_actions(graph, layout, index, %State{theme: theme} = state) do
    Enum.reduce(layout.actions, graph, fn a, g ->
      hovered? = state.hovered == {:row, index, {:action, a.id}}

      g
      |> then(fn g ->
        cond do
          hovered? -> box(g, a, theme.button_active)
          State.lit?(state, index) -> box(g, a, theme.button_background)
          true -> outline(g, a, theme.field_border)
        end
      end)
      |> glyph(a.action.glyph, a, theme.button_text, theme.font_size)
    end)
  end

  defp outline(graph, w, colour),
    do:
      Primitives.rrect(graph, {w.w, w.h, @radius},
        stroke: {1, colour},
        translate: {w.x, w.y}
      )

  defp row_trailing(graph, layout, %State{theme: theme} = state) do
    Enum.reduce(layout.trailing, graph, fn t, g ->
      Primitives.text(g, t.text,
        fill: state |> tone(t.tone) |> fade(state),
        font_size: theme.small_font_size,
        translate: {t.x, baseline(theme.row_height, theme.small_font_size)}
      )
    end)
  end

  defp render_empty(graph, nil, _state), do: graph

  defp render_empty(graph, %{lines: lines, action: action}, %State{theme: theme} = state) do
    graph =
      for {line, i} <- Enum.with_index(lines), reduce: graph do
        g ->
          Primitives.text(g, line,
            fill: fade(theme.dim_text, state),
            translate:
              {theme.padding,
               theme.padding + i * theme.row_height + baseline(theme.row_height, theme.font_size)}
          )
      end

    if action do
      {:button, id} = action.id
      hovered? = state.hovered == {:header, id}

      graph
      |> box(action, if(hovered?, do: theme.button_active, else: theme.button_background))
      |> centred(action.label, action, theme.button_text, theme.font_size)
    else
      graph
    end
  end

  # ── The tooltip ──────────────────────────────────────────────────────────

  defp update_tooltip(graph, old, new, moved?) do
    if moved? or old.hovered != new.hovered or old.scroll != new.scroll or
         old.rows_version != new.rows_version,
       do: graph |> Graph.delete(:row_pane_tooltip) |> render_tooltip(new),
       else: graph
  end

  # Drawn last, over the rows, and only when there is one.
  defp render_tooltip(graph, %State{theme: theme} = state) do
    tooltip =
      with {text, rect} <- tooltip_for(state),
           do: %{text: text, at: tooltip_at(text, rect, state)}

    Tooltip.add(graph, tooltip, theme, state.frame.size.width, id: :row_pane_tooltip)
  end

  defp tooltip_for(%State{hovered: {:row, index, {:action, id}}} = state) do
    rect = state |> State.row_layout(index) |> Map.fetch!(:actions) |> Enum.find(&(&1.id == id))

    if rect do
      top = State.header_height(state) + index * State.row_height(state) - state.scroll.offset_y
      {rect.action.tooltip, %{rect | y: top + rect.y}}
    end
  end

  defp tooltip_for(%State{hovered: {:header, id}} = state) do
    widget =
      Enum.find(
        State.header_widgets(state),
        &match?({kind, ^id} when kind in [:button, :action, :option, :picker, :toggle], &1.id)
      )

    with %{id: {kind, ^id}} <- widget,
         text when text != nil <- Map.fetch!(widget, kind).tooltip,
         do: {text, widget},
         else: (_none -> nil)
  end

  defp tooltip_for(%State{}), do: nil

  # Centred under the button, or over it at the foot of the pane.
  # Tooltip.add/5 puts its box ten right of and four below the point given.
  defp tooltip_at(text, rect, %State{theme: theme} = state) do
    size = Map.get(theme, :tooltip_font_size, 12)
    height = size + 14
    below = rect.y + rect.h

    y = if below + height + 4 <= state.frame.size.height, do: below, else: rect.y - height - 8
    {max(rect.x + rect.w / 2 - Tooltip.width(text, theme.font, size) / 2 - 10, -6), y}
  end

  # ── Colour ───────────────────────────────────────────────────────────────

  # `text`, `dim`, `heading` are the theme's own; the rest are the host's.
  defp tone(%State{theme: theme}, tone) do
    Map.fetch!(
      Map.merge(%{text: theme.text, dim: theme.dim_text, heading: theme.heading}, theme.tones),
      tone
    )
  end

  # Half way to the background: legible, clickable, and visibly not the latest.
  defp fade(colour, %State{busy?: false}), do: colour

  defp fade({r, g, b}, %State{theme: %{background: {br, bg, bb}}}),
    do: {div(r + br, 2), div(g + bg, 2), div(b + bb, 2)}
end
