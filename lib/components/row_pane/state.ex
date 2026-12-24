defmodule ScenicWidgets.RowPane.State do
  @moduledoc """
  What a `ScenicWidgets.RowPane` holds, and where everything in it sits.

  Rows are one height, so which rows are on screen, and which one is under the
  pointer, are divisions rather than searches. Drawing, hit testing and the
  semantic layer all take their rectangles from here.

  Two rows matter to the keyboard and they are not the same one. `selected_id`
  is the host's (what is open elsewhere); `cursor` is the pane's, the index of
  the row the arrow keys are on. The cursor goes to the selected row whenever
  the host selects another.
  """

  alias Scenic.Assets.Static
  alias ScenicWidgets.{DisplayText, PaneLook}
  alias ScenicWidgets.RowPane.Settings
  alias Widgex.Frame
  alias Widgex.Scroll.{ScrollReducer, ScrollRenderer, ScrollState}

  @default_theme %{
    background: {30, 30, 34},
    header_background: {38, 38, 44},
    border: {70, 70, 82},
    text: {220, 220, 228},
    dim_text: {150, 150, 162},
    heading: {160, 170, 200},
    # The names of branches.
    branch_text: {160, 170, 200},
    field_background: {22, 22, 26},
    field_border: {80, 80, 96},
    field_focus_border: {90, 140, 220},
    text_selection: {70, 110, 180},
    row_hover: {48, 48, 58},
    row_selected: {58, 72, 104},
    # Nil, or the colour of a strip at the left end of that row.
    selected_bar: nil,
    row_cursor: {90, 140, 220},
    marker: {90, 140, 220},
    button_background: {52, 52, 64},
    button_active: {70, 110, 180},
    button_text: {215, 220, 232},
    scrollbar_color: {120, 120, 132},
    font: :roboto_mono,
    font_size: 13,
    small_font_size: 11,
    row_height: 20,
    field_height: 28,
    padding: 8,
    indent: 14,
    # Of the rows alone: what is left of them, and how wide the column is that the
    # triangles of branches are in.
    row_padding: 8,
    chevron: 14,
    # `:column` has a leaf's badge in the column where a branch has its triangle:
    # the names are in line then, with a badge or without.
    badges: :inline,
    tones: %{}
  }

  # Rows drawn at least, either side of the viewport. The window moves by as
  # many at a time, so most notches of the wheel move what is there instead of
  # drawing it again.
  @overscan 4
  @gap 6

  defstruct [
    :id,
    # What its events and the names of its parts begin with.
    :tag,
    :frame,
    :theme,
    :scroll,
    :header,
    :empty,
    # How wide one character is, as a fraction of the font size.
    :advance,
    # A tuple: any row is one step away.
    rows: {},
    # id => index
    index: %{},
    # Changes when the rows do, so that finding out is one comparison.
    rows_version: 0,
    two_line?: false,
    # Is what is under a name put after it, on the one line?
    inline?: false,
    branches?: false,
    checks?: false,
    # Are the rows' actions there all the time?
    always?: false,
    busy?: false,
    selected_id: nil,
    # The selection already scrolled to. A selected row can arrive after its
    # selection does, and is revealed then, once.
    revealed_id: nil,
    cursor: nil,
    focused: false,
    # The key that ticks the row under the cursor, with Mod and Alt held.
    check_key: nil,
    # Who has the keys while the pane is focused, :rows or :filter.
    keys: :rows,
    filter_text: "",
    filter_drag?: false,
    # nil | {:row, index, nil | :check | :toggle | {:action, id}} | {:header, id} |
    # :gear | :close | {:setting, id, value}
    hovered: nil,
    # The panel under the gear: see `ScenicWidgets.RowPane.Settings`.
    settings_open?: false,
    settings_scroll: 0,
    # nil | {pointer_y, offset}
    settings_drag: nil,
    # nil | the id of the select in it that is open
    settings_select: nil,
    scrollbar_drag: nil,
    scrollbar_drag_start: nil,
    scrollbar_drag_offset: nil
  ]

  @doc "The theme every pane starts from; a host overrides keys piecemeal."
  def default_theme, do: @default_theme

  def new(%{id: id, frame: frame, model: model} = data) do
    theme = Map.merge(@default_theme, Map.get(data, :theme, %{}))

    %__MODULE__{
      id: id,
      tag: Map.get(data, :tag, :row_pane),
      frame: frame,
      theme: theme,
      advance: advance(theme),
      focused: Map.get(data, :focused, false),
      filter_text: Map.get(data, :filter_text, ""),
      scroll: ScrollState.new(frame, direction: :vertical, content_height: 0)
    }
    |> put_model(model)
  end

  # ── Changes from the host ────────────────────────────────────────────────

  @doc "Everything the host describes, replaced. What the user is doing stays."
  def put_model(
        %__MODULE__{} = state,
        %{
          rows: rows,
          selected_id: selected_id,
          busy?: busy?,
          header: %{lines: _, close?: _, filter: _, buttons: _} = header,
          empty: empty
        } = model
      )
      when is_list(rows) and is_boolean(busy?) do
    header =
      Map.merge(%{title: nil, settings: [], actions: [], controls: [], toggles: []}, header)

    Enum.each(header.controls, &check_control/1)

    always? = Map.get(model, :actions, :lit) == :always

    %{
      state
      | header: header,
        empty: empty,
        busy?: busy?,
        always?: always?,
        inline?: Map.get(model, :sublabels, :under) == :inline,
        check_key: Map.get(model, :check_key)
    }
    |> put_rows(rows)
    |> put_height()
    |> leave_filter()
    |> find_first_match()
    |> resize_scroll()
    |> select(selected_id)
  end

  # The field that had the keys is not there any more.
  defp leave_filter(%__MODULE__{keys: :filter, header: %{filter: nil}} = state),
    do: %{state | keys: :rows, filter_drag?: false}

  defp leave_filter(state), do: state

  defp check_control(%{kind: :segmented, options: [_ | _] = options}),
    do: for(%{id: _, label: _, active?: _, tooltip: _} <- options, do: :ok)

  defp check_control(%{kind: :picker, id: _, caption: _, label: _, tooltip: _, beside: _}),
    do: :ok

  defp put_rows(%__MODULE__{rows: old} = state, rows) do
    case List.to_tuple(rows) do
      ^old ->
        state

      new ->
        Enum.each(rows, &check_row/1)

        %{
          state
          | rows: new,
            index: rows |> Enum.with_index() |> Map.new(fn {row, i} -> {row.id, i} end),
            rows_version: state.rows_version + 1,
            branches?: Enum.any?(rows, &(&1.kind == :branch)),
            checks?: Enum.any?(rows, &(&1.check != nil))
        }
        |> keep_cursor(old)
        |> keep_hover()
    end
  end

  defp put_height(%__MODULE__{rows: rows} = state) do
    under? = rows |> Tuple.to_list() |> Enum.any?(&(&1.sublabel != nil))
    %{state | two_line?: under? and not state.inline?}
  end

  # Every row is checked on arrival, not when it is first scrolled to.
  defp check_row(
         %{
           id: _,
           label: label,
           sublabel: _,
           depth: depth,
           kind: kind,
           badge: _,
           trailing: trailing,
           marker: marker,
           struck?: struck?,
           actions: actions,
           check: check
         } = row
       )
       when is_binary(label) and is_integer(depth) and depth >= 0 and is_list(trailing) and
              marker in [nil, :dot] and is_boolean(struck?) and is_list(actions) and
              check in [nil, true, false, :mixed],
       do: check_kind(kind, row)

  defp check_kind(kind, _row) when kind in [:leaf, :note], do: :ok

  defp check_kind(kind, %{expanded?: open?})
       when kind in [:branch, :section] and is_boolean(open?),
       do: :ok

  # The cursor stays on its row, or if the row is gone, at its place in the list.
  defp keep_cursor(%__MODULE__{cursor: nil} = state, _old), do: state

  defp keep_cursor(%__MODULE__{} = state, old) do
    count = row_count(state)
    id = elem(old, state.cursor).id

    cursor =
      case state.index do
        %{^id => i} -> i
        _ when count == 0 -> nil
        _ -> min(state.cursor, count - 1)
      end

    %{state | cursor: cursor}
  end

  # Typing in the filter takes the cursor away (`Reducer.filter/2`); the first
  # row that comes back is the one Enter opens: a leaf, not the branch it is in.
  defp find_first_match(%__MODULE__{cursor: nil, keys: :filter, rows: rows} = state)
       when rows != {} do
    first = Enum.find(0..(tuple_size(rows) - 1), 0, &(elem(rows, &1).kind == :leaf))
    %{state | cursor: first}
  end

  defp find_first_match(state), do: state

  defp keep_hover(%__MODULE__{hovered: {:row, i, _part}} = state)
       when i >= tuple_size(state.rows),
       do: %{state | hovered: nil}

  defp keep_hover(state), do: state

  @doc "The host's selected row: highlighted, and brought into view when it changes."
  def select(%__MODULE__{} = state, id) do
    state = %{state | selected_id: id}

    case state.index do
      %{^id => i} when id != state.revealed_id ->
        show_row(%{state | cursor: i, revealed_id: id}, i)

      _ when id == nil ->
        %{state | revealed_id: nil}

      _ ->
        state
    end
  end

  def put_frame(%__MODULE__{} = state, frame), do: resize_scroll(%{state | frame: frame})

  def put_theme(%__MODULE__{} = state, theme) do
    theme = Map.merge(state.theme, theme)
    resize_scroll(%{state | theme: theme, advance: advance(theme)})
  end

  # The bar is there whenever there is something to scroll to.
  defp resize_scroll(%__MODULE__{} = state) do
    scroll =
      state.scroll
      |> ScrollState.update_viewport_size(body_frame(state))
      |> ScrollState.update_content_size(
        state.frame.size.width,
        row_count(state) * row_height(state)
      )
      |> ScrollReducer.show_scrollbars()

    %{state | scroll: scroll}
  end

  # ── The rows ─────────────────────────────────────────────────────────────

  def row_count(%__MODULE__{rows: rows}), do: tuple_size(rows)
  def row_at(%__MODULE__{rows: rows}, index), do: elem(rows, index)

  @doc "One height for every row: two lines if any row has a sublabel."
  def row_height(%__MODULE__{two_line?: true, theme: theme}),
    do: theme.row_height + theme.small_font_size + 4

  def row_height(%__MODULE__{theme: theme}), do: theme.row_height

  @doc "`{first, count}` of the rows that are drawn."
  def visible_window(%__MODULE__{} = state) do
    h = row_height(state)
    first = max((div(trunc(state.scroll.offset_y / h), @overscan) - 1) * @overscan, 0)
    on_screen = ceil(body_frame(state).size.height / h) + 1
    last = min(first + on_screen + 3 * @overscan, row_count(state))
    {first, max(last - first, 0)}
  end

  @doc "The indexes in that window."
  def visible_indexes(%__MODULE__{} = state) do
    {first, count} = visible_window(state)
    first..(first + count - 1)//1
  end

  @doc "Scroll as little as brings a row into view."
  def show_row(%__MODULE__{} = state, index) do
    h = row_height(state)

    %{
      state
      | scroll: ScrollReducer.scroll_to_show(state.scroll, {0, index * h, 1, h})
    }
  end

  @doc "Scroll until a row is this far below the top of the list, or as near as it can be."
  def show_at(%__MODULE__{} = state, id, below) do
    case state.index do
      %{^id => i} ->
        offset = i * row_height(state) - below
        most = ScrollState.max_offset_y(state.scroll)
        %{state | scroll: %{state.scroll | offset_y: offset |> max(0) |> min(most)}}

      _not_listed ->
        state
    end
  end

  @doc "The row the arrow keys are on, or nil."
  def cursor_row(%__MODULE__{cursor: nil}), do: nil
  def cursor_row(%__MODULE__{cursor: i} = state), do: row_at(state, i)

  @doc "Move the cursor to a row and bring it into view."
  def put_cursor(%__MODULE__{} = state, index), do: show_row(%{state | cursor: index}, index)

  # ── Geometry: the header ─────────────────────────────────────────────────

  @doc """
  The header's rectangles, in the pane's own coordinates. Each is
  `%{id:, x:, y:, w:, h:}` with whatever it was described by; ids are
  `:title`, `:gear`, `:close`, `:filter`, `{:option, id}`, `{:picker, id}`, `{:line, index}`,
  `{:toggle, id}`, `{:action, id}` and `{:button, id}`. A line in parts has
  one for each, `{:line, {index, part}}`.
  """
  def header_widgets(%__MODULE__{header: header, theme: theme, frame: frame} = state) do
    pad = theme.padding
    right = frame.size.width - pad
    size = theme.row_height

    {choices, _y} = choices(state)
    top = lines_top(state)

    # The first line is the title, unless there is something over it.
    title? = header.controls == [] and header.title == nil

    lines =
      for {line, i} <- Enum.with_index(header.lines),
          room =
            if(i == 0 and title? and header.close?,
              do: right - size - @gap - pad,
              else: right - pad
            ),
          font_size = if(i == 0 and title?, do: theme.font_size, else: theme.small_font_size),
          widget <- line_widgets(state, line, i, room, font_size),
          do: %{widget | y: widget.y + top - pad}

    {toggles, _y} = toggles(state)

    top_row(state) ++
      choices ++ lines ++ toggles ++ header_actions(state) ++ controls(state, right)
  end

  # The title with the gear and the close; or the close alone, in its corner.
  defp top_row(%__MODULE__{header: %{title: nil, close?: false}}), do: []

  defp top_row(%__MODULE__{header: %{title: nil}, theme: theme} = state) do
    size = theme.row_height
    x = state.frame.size.width - theme.padding - size
    [%{id: :close, x: x, y: theme.padding - 2, w: size, h: size}]
  end

  defp top_row(%__MODULE__{header: header, theme: theme} = state) do
    close = PaneLook.close_rect(theme, state.frame.size.width)
    gear = Settings.gear_rect(state)
    left = if header.settings == [], do: close.x, else: gear.x
    room = left - @gap - theme.padding
    text = clip(header.title, room, advance_px(state, theme.small_font_size))

    title = %{
      id: :title,
      text: text,
      x: theme.padding,
      y: theme.padding,
      w: room,
      h: theme.row_height
    }

    [title] ++
      if(header.settings == [], do: [], else: [Map.put(gear, :id, :gear)]) ++
      if(header.close?, do: [Map.put(close, :id, :close)], else: [])
  end

  # ── What is chosen between, over the lines ──

  defp choices(%__MODULE__{header: header, theme: theme} = state) do
    header.controls
    |> Enum.with_index()
    |> Enum.flat_map_reduce(top(state), fn {control, i}, y ->
      close? = i == 0 and header.close? and header.title == nil
      choice(control, state, y, if(close?, do: theme.row_height + @gap, else: 0))
    end)
  end

  defp top(%__MODULE__{header: %{title: nil}, theme: theme}), do: theme.padding
  defp top(%__MODULE__{theme: theme}), do: PaneLook.under_title(theme)

  # The names side by side, equally wide; or under each other where they do not
  # fit, for a name cut short is no choice.
  defp choice(%{kind: :segmented, options: options}, %{theme: theme} = state, y, taken) do
    room = state.frame.size.width - 2 * theme.padding - taken
    h = theme.row_height - 6
    size = theme.small_font_size
    longest = options |> Enum.map(&text_width(state, &1.label, size)) |> Enum.max()
    w = room / length(options)

    if longest + 12 <= w do
      {for(
         {option, i} <- Enum.with_index(options),
         do: segment(option, theme.padding + i * w, y, w, h)
       ), y + h + 6}
    else
      {for(
         {option, i} <- Enum.with_index(options),
         do: segment(option, theme.padding, y + i * h, room, h)
       ), y + length(options) * h + 6}
    end
  end

  defp choice(%{kind: :picker, beside: beside} = picker, %{theme: theme} = state, y, taken) do
    room = state.frame.size.width - 2 * theme.padding - taken
    h = control_height(theme)
    w = if beside, do: room - h - 4, else: room

    button =
      if beside,
        do: [
          %{id: {:button, beside.id}, button: beside, x: theme.padding + w + 4, y: y, w: h, h: h}
        ],
        else: []

    picker = %{id: {:picker, picker.id}, picker: picker, x: theme.padding, y: y, w: w, h: h}
    {[picker | button], y + h + 4}
  end

  defp segment(option, x, y, w, h),
    do: %{id: {:option, option.id}, option: option, x: x, y: y, w: w, h: h}

  defp control_height(theme), do: theme.row_height + 4

  # ── What is on or off, under them ──

  # A name too long for the pane takes another line.
  defp toggles(%__MODULE__{header: header, theme: theme} = state) do
    size = theme.small_font_size
    x = check_size(theme) + @gap
    room = state.frame.size.width - 2 * theme.padding - x
    limit = max(trunc(room / advance_px(state, size)), 1)

    Enum.map_reduce(header.toggles, lines_end(state), fn toggle, y ->
      lines = wrap(toggle.label, limit)
      w = lines |> Enum.map(&text_width(state, &1, size)) |> Enum.max()
      h = length(lines) * theme.row_height

      {%{
         id: {:toggle, toggle.id},
         toggle: toggle,
         lines: lines,
         x: theme.padding,
         y: y,
         w: x + min(w, room),
         h: h
       }, y + h}
    end)
  end

  # Beside each other for as long as there is room, and then in another row.
  defp header_actions(%__MODULE__{header: header, theme: theme} = state) do
    right = state.frame.size.width - theme.padding
    h = theme.row_height + 4

    {widgets, _end} =
      Enum.map_reduce(header.actions, {theme.padding, toggles_end(state)}, fn action, {x, y} ->
        w = min(text_width(state, action.label, theme.font_size) + 16, right - theme.padding)

        {x, y} =
          if x > theme.padding and x + w > right, do: {theme.padding, y + h + 4}, else: {x, y}

        {%{id: {:action, action.id}, action: action, x: x, y: y, w: w, h: h}, {x + w + 4, y}}
      end)

    widgets
  end

  # Each part of a line starts where the one before it ends, and what there is
  # no room for is left out.
  defp line_widgets(state, %{parts: parts, tone: tone}, i, room, font_size) do
    {widgets, _x} =
      parts
      |> Enum.with_index()
      |> Enum.flat_map_reduce(0, fn {{text, id}, part}, x ->
        if room - x < advance_px(state, font_size) do
          {[], room}
        else
          line = %{text: text, tone: tone, id: id}
          widget = line_widget(state, {:line, {i, part}}, line, i, {x, room - x}, font_size)
          {[widget], x + widget.w}
        end
      end)

    widgets
  end

  defp line_widgets(state, line, i, room, font_size),
    do: [line_widget(state, {:line, i}, line, i, {0, room}, font_size)]

  defp line_widget(%{theme: theme} = state, id, line, i, {x, room}, font_size) do
    text = clip(line.text, room, advance_px(state, font_size))

    %{
      id: id,
      line: line,
      text: text,
      font_size: font_size,
      x: theme.padding + x,
      y: theme.padding + i * theme.row_height,
      w: text_width(state, text, font_size),
      h: theme.row_height
    }
  end

  defp controls(%__MODULE__{header: header, theme: theme} = state, right) do
    y = controls_y(state)
    h = theme.field_height
    count = length(header.buttons)
    first_x = right - count * h - max(count - 1, 0) * 4

    buttons =
      for {button, i} <- Enum.with_index(header.buttons),
          do: %{
            id: {:button, button.id},
            button: button,
            x: first_x + i * (h + 4),
            y: y,
            w: h,
            h: h
          }

    filter =
      if header.filter do
        field_right = if count == 0, do: right, else: first_x - @gap
        [%{id: :filter, x: theme.padding, y: y, w: max(field_right - theme.padding, 1), h: h}]
      else
        []
      end

    filter ++ buttons
  end

  defp controls_y(%__MODULE__{} = state) do
    case List.last(header_actions(state)) do
      nil -> toggles_end(state)
      last -> last.y + last.h + 6
    end
  end

  defp lines_top(%__MODULE__{header: %{controls: []}} = state), do: top(state)
  defp lines_top(state), do: state |> choices() |> elem(1)

  defp lines_end(%__MODULE__{header: header, theme: theme} = state) do
    close = if header.close? and header.controls == [] and header.title == nil, do: 1, else: 0
    lines = max(length(header.lines), close)
    lines_top(state) + lines * theme.row_height + if(lines == 0, do: 0, else: 4)
  end

  defp toggles_end(%__MODULE__{header: %{toggles: []}} = state), do: lines_end(state)
  defp toggles_end(state), do: (state |> toggles() |> elem(1)) + 4

  @doc "Where the rows begin. A header with nothing in it takes no room."
  def header_height(%__MODULE__{
        header: %{
          title: nil,
          lines: [],
          close?: false,
          filter: nil,
          buttons: [],
          actions: [],
          controls: [],
          toggles: []
        }
      }),
      do: 0

  def header_height(%__MODULE__{header: %{filter: nil, buttons: []}} = state),
    do: controls_y(state) + 2

  def header_height(%__MODULE__{theme: theme} = state),
    do: controls_y(state) + theme.field_height + theme.padding

  @doc "The filter field's rectangle, or nil when the host asked for none."
  def filter_rect(%__MODULE__{} = state),
    do: Enum.find(header_widgets(state), &(&1.id == :filter))

  @doc "The part of the frame the rows scroll in."
  def body_frame(%__MODULE__{frame: frame} = state) do
    top = header_height(state)
    Frame.new(%{pin: {0, top}, size: {frame.size.width, max(frame.size.height - top, 0)}})
  end

  # ── Geometry: a row ──────────────────────────────────────────────────────

  @doc """
  Everything in the row at `index`, measured from the row's own corner. The
  actions take the trailing texts' place while the pointer or the cursor is on
  the row, or are at the right of them all the time, and are always where a click
  finds them. Where the name would be left too little room the texts give way, and
  then all the actions but the last, until the pointer or the cursor is there.
  """
  def row_layout(%__MODULE__{} = state, index), do: row_layout(state, index, row_at(state, index))

  # A bar over a part of the list: its name and what is counted at the left, what
  # opens and shuts it at the far right, and its buttons beside that.
  defp row_layout(%__MODULE__{theme: theme} = state, _index, %{kind: :section} = row) do
    size = PaneLook.button_size(theme)
    small = theme.small_font_size
    right = rows_right(state)
    top = (row_height(state) - size) / 2
    toggle = %{x: right - size, y: top, w: size, h: size}

    actions =
      for {action, i} <- row.actions |> Enum.reverse() |> Enum.with_index(1),
          do: %{
            id: action.id,
            action: action,
            x: toggle.x - i * (size + 2),
            y: top,
            w: size,
            h: size
          }

    left = Enum.min([toggle.x | Enum.map(actions, & &1.x)]) - @gap
    label = clip(row.label, left - theme.padding, advance_px(state, small))
    x = theme.padding + text_width(state, label, small) + advance_px(state, small)

    {trailing, _x} =
      Enum.flat_map_reduce(row.trailing, x, fn %{text: text, tone: tone}, x ->
        width = text_width(state, text, small)

        if x + width > left,
          do: {[], x},
          else: {[%{text: text, tone: tone, x: x}], x + width + advance_px(state, small)}
      end)

    %{
      row: row,
      check: nil,
      toggle: toggle,
      label: label,
      label_x: theme.padding,
      trailing: trailing,
      actions: actions,
      actions_shown?: true
    }
  end

  defp row_layout(%__MODULE__{theme: theme} = state, index, row) do
    size = theme.font_size
    advance = advance_px(state, size)
    right = rows_right(state)
    box = check_size(theme)

    left =
      theme.row_padding + if(state.checks?, do: box + @gap, else: 0) + row.depth * theme.indent

    column? = theme.badges == :column
    x = left + if(state.branches? or column?, do: theme.chevron, else: 0)

    badge_width =
      if row.badge && not column?, do: text_width(state, row.badge.text, size) + advance, else: 0

    label_x = x + badge_width

    crowded? = right - label_x < actions_width(row, theme) + least(row, 8) * advance
    last_only? = state.always? and crowded? and not lit?(state, index)
    row_actions = if last_only?, do: Enum.take(row.actions, -1), else: row.actions
    actions = actions(row_actions, right, theme)
    actions_left = Enum.min([right | Enum.map(actions, &(&1.x - @gap))])

    {trailing, trailing_left} =
      row.trailing
      |> Enum.reverse()
      |> Enum.map_reduce(if(state.always?, do: actions_left, else: right), fn %{
                                                                                text: text,
                                                                                tone: tone
                                                                              },
                                                                              edge ->
        width = text_width(state, text, theme.small_font_size)
        {%{text: text, tone: tone, x: edge - width}, edge - width - @gap}
      end)

    {trailing, trailing_left} =
      if state.always? and trailing_left - label_x < least(row, 12) * advance,
        do: {[], actions_left},
        else: {trailing, trailing_left}

    actions_shown? = actions != [] and (state.always? or lit?(state, index))
    text_right = if actions_shown? and not state.always?, do: actions_left, else: trailing_left

    label = clip(row.label, text_right - label_x, advance)
    label_width = text_width(state, label, size)

    # Under the name, or after it in what room there is.
    sublabel_x = if state.inline?, do: label_x + label_width + advance, else: label_x
    sublabel_right = if state.inline?, do: text_right, else: right

    %{
      row: row,
      check:
        if(row.check != nil,
          do: %{x: theme.row_padding, y: (theme.row_height - box) / 2, w: box, h: box}
        ),
      toggle:
        if(row.kind == :branch, do: %{x: left, y: 0, w: theme.chevron, h: theme.row_height}),
      marker_x: if(column?, do: left - 5, else: x - 4),
      badge_x: if(column?, do: left + 1, else: x),
      label: label,
      label_x: label_x,
      label_width: label_width,
      sublabel_x: sublabel_x,
      sublabel: sublabel(state, row, sublabel_right - sublabel_x),
      trailing: trailing,
      actions: actions,
      actions_shown?: actions_shown?
    }
  end

  defp least(row, cells), do: min(DisplayText.cells(row.label), cells)

  defp actions_width(%{actions: actions}, theme),
    do: length(actions) * (theme.row_height + 1) + @gap

  defp actions(actions, right, theme) do
    size = theme.row_height - 2
    count = length(actions)

    for {action, i} <- Enum.with_index(actions),
        do: %{
          id: action.id,
          action: action,
          x: right - (count - i) * size - (count - 1 - i) * 3,
          y: 1,
          w: size,
          h: size
        }
  end

  defp sublabel(_state, %{sublabel: nil}, _room), do: nil

  defp sublabel(%__MODULE__{theme: theme} = state, %{sublabel: text, kind: :note}, room),
    do: clip(text, room, advance_px(state, theme.small_font_size))

  defp sublabel(%__MODULE__{theme: theme} = state, %{sublabel: text}, room),
    do: clip_start(text, room, advance_px(state, theme.small_font_size))

  @doc "Does the row show its actions: the pointer is on it, or the cursor with the keys?"
  def lit?(%__MODULE__{hovered: {:row, index, _part}}, index), do: true
  def lit?(%__MODULE__{} = state, index), do: cursor_shown?(state, index)

  def cursor_shown?(%__MODULE__{cursor: index, focused: true}, index), do: true
  def cursor_shown?(%__MODULE__{}, _index), do: false

  def check_size(theme), do: theme.font_size - 1

  # Short of the scrollbar's lane, which takes the clicks made in it.
  defp rows_right(%__MODULE__{frame: frame, theme: theme} = state) do
    if ScrollState.scrollable_y?(state.scroll),
      do: frame.size.width - ScrollRenderer.inset() - 2,
      else: frame.size.width - theme.padding
  end

  @doc "The empty message, wrapped, and its button: `%{lines:, action: nil | rect}`."
  def empty_layout(%__MODULE__{rows: {}, empty: %{text: text, action: action}} = state) do
    %{theme: theme, frame: frame} = state
    limit = trunc((frame.size.width - 2 * theme.padding) / advance_px(state, theme.font_size))
    lines = wrap(text, max(limit, 1))
    y = theme.padding + length(lines) * theme.row_height + 4

    %{
      lines: lines,
      action:
        if(action,
          do: %{
            id: {:button, action.id},
            label: action.label,
            x: theme.padding,
            y: y,
            w: text_width(state, action.label, theme.font_size) + 16,
            h: theme.row_height + 4
          }
        )
    }
  end

  def empty_layout(%__MODULE__{}), do: nil

  # ── Hit testing ──────────────────────────────────────────────────────────

  @doc """
  What is at a point: `nil`, `:gear`, `:close`, `:filter`, `{:setting, id, value}`
  and the other parts of an open panel of settings (`Settings.hit/2`), `{:header, id}` for anything
  the host gave an id in the header or the empty message, or
  `{:row, index, part}`.
  """
  def hit_test(%__MODULE__{} = state, point) do
    # Over everything else, and past the pane's own edge.
    case Settings.hit(state, point) do
      nil -> hit_pane(state, point)
      setting -> setting
    end
  end

  defp hit_pane(state, {x, y} = point) do
    cond do
      not inside?(state, point) ->
        nil

      y < header_height(state) ->
        state |> header_widgets() |> Enum.find(&in_rect?(&1, point)) |> header_target()

      true ->
        hit_body(state, x, y - header_height(state))
    end
  end

  defp header_target(%{id: {:line, _}, line: %{id: nil}}), do: nil
  defp header_target(%{id: {:line, _}, line: %{id: id}}), do: {:header, id}
  defp header_target(%{id: {:button, _}, button: %{enabled?: false}}), do: nil

  defp header_target(%{id: {kind, id}}) when kind in [:button, :option, :picker, :toggle],
    do: {:header, id}

  defp header_target(%{id: {:action, _}, action: %{enabled?: false}}), do: nil
  defp header_target(%{id: {:action, id}}), do: {:header, id}
  defp header_target(%{id: :title}), do: nil
  defp header_target(%{id: id}), do: id
  defp header_target(nil), do: nil

  defp hit_body(%__MODULE__{rows: {}} = state, x, y) do
    case empty_layout(state) do
      %{action: %{id: {:button, id}} = rect} -> if in_rect?(rect, {x, y}), do: {:header, id}
      _ -> nil
    end
  end

  defp hit_body(%__MODULE__{} = state, x, y) do
    h = row_height(state)
    index = trunc((y + state.scroll.offset_y) / h)

    if index < row_count(state) do
      layout = row_layout(state, index)
      {:row, index, row_part(layout, x, y + state.scroll.offset_y - index * h)}
    end
  end

  # The tick box and the triangle are small: their whole column answers.
  defp row_part(layout, x, y) do
    action = Enum.find(layout.actions, &in_rect?(&1, {x, y}))

    cond do
      action -> {:action, action.id}
      layout.check && x < layout.check.x + layout.check.w + @gap / 2 -> :check
      layout.toggle && in_column?(layout.toggle, x) -> :toggle
      true -> nil
    end
  end

  defp in_column?(%{x: left, w: w}, x), do: x >= left and x < left + w

  @doc "Is the point on the pane? The wheel arrives from everywhere."
  def inside?(%__MODULE__{frame: frame}, {x, y}),
    do: x >= 0 and x <= frame.size.width and y >= 0 and y <= frame.size.height

  defp in_rect?(%{x: rx, y: ry, w: w, h: h}, {x, y}),
    do: x >= rx and x < rx + w and y >= ry and y < ry + h

  # ── Text ─────────────────────────────────────────────────────────────────
  #
  # The font is taken to be monospaced, as SearchPane takes it: a row is laid
  # out by counting characters.

  defp advance(%{font: font}) do
    {:ok, {Static.Font, metrics}} = Static.meta(font)
    FontMetrics.width("0", 100, metrics) / 100
  end

  def advance_px(%__MODULE__{advance: advance}, font_size), do: advance * font_size

  def text_width(%__MODULE__{} = state, text, font_size),
    do: DisplayText.cells(text) * advance_px(state, font_size)

  @doc "As much of a text as fits, its start kept."
  def clip(text, room, advance) do
    limit = max(trunc(room / advance), 0)

    cond do
      DisplayText.cells(text) <= limit -> text
      limit == 0 -> ""
      true -> take_cells(String.graphemes(text), limit - 1) <> "…"
    end
  end

  # Its end kept: the last folders of a path say more than the first.
  defp clip_start(text, room, advance) do
    limit = max(trunc(room / advance), 0)

    cond do
      DisplayText.cells(text) <= limit ->
        text

      limit == 0 ->
        ""

      true ->
        kept = text |> String.graphemes() |> Enum.reverse() |> take_cells(limit - 1)
        "…" <> String.reverse(kept)
    end
  end

  defp take_cells(graphemes, limit) do
    graphemes
    |> Enum.reduce_while({[], 0}, fn g, {kept, used} ->
      used = used + DisplayText.cells(g)
      if used > limit, do: {:halt, {kept, used}}, else: {:cont, {[g | kept], used}}
    end)
    |> elem(0)
    |> Enum.reverse()
    |> Enum.join()
  end

  @doc "A tooltip's text in as many lines as it takes to stay within the pane."
  def fold(%__MODULE__{theme: theme, frame: frame}, text) do
    size = Map.get(theme, :tooltip_font_size, 12)
    limit = max(trunc((frame.size.width - 24) / (advance(theme) * size)), 1)

    text |> String.split("\n") |> Enum.flat_map(&wrap(&1, limit)) |> Enum.join("\n")
  end

  defp wrap(text, limit) do
    text
    |> String.split(" ")
    |> Enum.reduce([], fn
      word, [] ->
        [word]

      word, [line | done] ->
        if DisplayText.cells(line) + 1 + DisplayText.cells(word) <= limit,
          do: [line <> " " <> word | done],
          else: [word, line | done]
    end)
    |> Enum.reverse()
  end
end
