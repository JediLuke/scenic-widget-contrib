defmodule ScenicWidgets.RowPane.Settings do
  @moduledoc """
  The panel of settings under the gear of a `ScenicWidgets.RowPane`: menu rows, as
  SearchPane's are, drawn and laid out by `ScenicWidgets.Menu.Dropdown`.

  It is over the rows, and may hang out of the pane. Whether it is open, how far it
  is wound and which of its selects is open are the pane's; what the settings are
  is the host's, which hears `{:setting, id, value}` and sends the model again.
  """

  alias ScenicWidgets.DisplayText
  alias ScenicWidgets.Menu.{Dropdown, Model}
  alias ScenicWidgets.PaneLook
  alias ScenicWidgets.RowPane.State

  # Never less high than this many rows, however low the window.
  @least_rows 3
  @gap 24
  # What a menu row has beside its words: a box to tick, and air.
  @tick 28

  @doc "The settings as they are drawn: with the select open that the user opened."
  def rows(%State{header: %{settings: rows}, settings_select: open}) do
    Enum.map(rows, fn
      %Model.Select{id: id} = select -> %{select | expanded?: id == open}
      row -> row
    end)
  end

  def theme(%State{theme: theme}), do: PaneLook.dropdown_theme(theme)

  @doc "Where the gear is, left of the close."
  def gear_rect(%State{theme: theme, frame: frame}) do
    close = PaneLook.close_rect(theme, frame.size.width)
    %{close | x: close.x - close.w - 4}
  end

  @doc "Where the panel and the rows in it are, as `Dropdown.layout/3` has it."
  def layout(%State{theme: theme, frame: frame} = state) do
    rows = rows(state)
    gear = gear_rect(state)
    top = gear.y + gear.h + 2

    max_height =
      max(frame.size.height - top - theme.padding, @least_rows * theme.row_height)

    {x, y, width} =
      PaneLook.settings_anchor(
        rows,
        theme,
        frame.size.width,
        gear.x + gear.w / 2,
        top,
        max_height
      )

    # A pane as wide as a search needs has room for the labels. A narrow one has
    # not, and the panel is over what is beside it already.
    Dropdown.layout(rows, theme(state),
      x: max(x, 0),
      y: y,
      width: max(width, needed(state, rows, max_height)),
      max_height: max_height,
      scroll: state.settings_scroll
    )
  end

  defp needed(%State{theme: theme} = state, rows, max_height) do
    wide = &(DisplayText.cells(&1) * State.advance_px(state, theme.small_font_size))
    look = theme(state)

    widest =
      rows
      |> Enum.map(fn
        %Model.Segmented{} = row ->
          8 + wide.(row.label) + @gap + Dropdown.segmented_track_width(row, look) + 8

        %Model.Select{} = row ->
          8 + wide.(row.label) + @gap + row.option_width + 8

        row ->
          @tick * Dropdown.ui_scale(look) + wide.(row.label) + 8
      end)
      |> Enum.max()

    ceil(widest) + 2 * PaneLook.settings_pad() + Dropdown.bar_lane(rows, look, max_height)
  end

  @doc """
  What of the panel is at a point: nil, `:panel`, `{:bar, :thumb | {:track, along}}`,
  or `{:setting, id, value}`, where the value is the choice that is there, or nil.
  """
  def hit(%State{settings_open?: false}, _point), do: nil

  def hit(%State{} = state, point) do
    layout = layout(state)

    case Dropdown.scrollbar_hit(layout, point) do
      nil -> layout |> Dropdown.row_at(point) |> choice(state, layout)
      bar -> {:bar, bar}
    end
  end

  defp choice(none, _state, _layout) when none in [nil, :panel], do: none

  defp choice({id, at}, state, layout) do
    width = Map.fetch!(layout.items, id).width

    case row(state, id) do
      %Model.Segmented{} = row ->
        {:setting, id, Dropdown.segmented_hit(row, at, width, theme(state))}

      %Model.Select{} = row ->
        case Dropdown.select_hit(row, at, width, theme(state)) do
          {:option, value} -> {:setting, id, value}
          _header_or_beside -> {:setting, id, nil}
        end

      _toggle_or_item ->
        {:setting, id, nil}
    end
  end

  defp row(state, id), do: Enum.find(rows(state), &(&1.id == id))

  @doc "Open the panel at its top, or shut it."
  def open(%State{} = state, open?) do
    {%{
       state
       | settings_open?: open?,
         settings_scroll: 0,
         settings_drag: nil,
         settings_select: nil
     }, [{:settings_open, open?}]}
  end

  @doc "A press on what `hit/2` found, the thumb of the bar excepted."
  def press(state, :panel), do: {state, []}

  def press(state, {:bar, {:track, along}}),
    do: {%{state | settings_scroll: Dropdown.page(layout(state), along)}, []}

  def press(state, {:setting, id, value}) do
    case {row(state, id), value} do
      {%Model.Toggle{enabled?: true, checked?: on?}, nil} ->
        {state, [{:setting, id, not on?}]}

      {%Model.Item{enabled?: true}, nil} ->
        {state, [{:setting, id, :activate}]}

      # On its name: of two the other one, as in a search.
      {%Model.Segmented{} = row, nil} ->
        [next | _] = for {choice, _} <- Model.segments(row), choice != row.value, do: choice
        {state, [{:setting, id, next}]}

      {%Model.Segmented{value: value}, value} ->
        {state, []}

      {%Model.Select{expanded?: open?}, nil} ->
        {%{state | settings_select: if(open?, do: nil, else: id)}, []}

      {%module{}, value} when module in [Model.Segmented, Model.Select] ->
        {%{state | settings_select: nil}, [{:setting, id, value}]}

      _cannot_be_used ->
        {state, []}
    end
  end

  def wheel(%State{} = state, dy),
    do: %{state | settings_scroll: Dropdown.wheel(layout(state), state.settings_scroll, dy)}

  def grab(%State{} = state, {_x, y}), do: %{state | settings_drag: {y, state.settings_scroll}}

  def drag(%State{settings_drag: {from, offset}} = state, {_x, y}),
    do: %{state | settings_scroll: Dropdown.drag(layout(state), offset, y - from)}

  @doc "Is the pointer on the panel, or on the gear it hangs from?"
  def over?(%State{} = state, {x, y}) do
    panel = layout(state)
    gear = gear_rect(state)

    in_rect?(%{x: panel.x, y: panel.y, w: panel.width, h: panel.height}, x, y) or
      in_rect?(gear, x, y) or in_rect?(%{gear | y: gear.y + gear.h, h: 3}, x, y)
  end

  defp in_rect?(r, x, y), do: x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h

  @doc "The panel in the host's coordinates, or nil: what is under it is to leave clicks alone."
  def rect(%State{settings_open?: false}), do: nil

  def rect(%State{frame: %{pin: %{point: {x, y}}}} = state) do
    panel = layout(state)
    %{x: x + panel.x, y: y + panel.y, width: panel.width, height: panel.height}
  end

  def render(graph, %State{settings_open?: false}), do: graph

  def render(graph, %State{} = state) do
    {hovered, option} =
      case state.hovered do
        {:setting, id, value} -> {id, value}
        _another -> {nil, nil}
      end

    Dropdown.render(graph, rows(state), layout(state),
      theme: theme(state),
      hovered: hovered,
      hovered_select_option: option,
      show_shortcuts: false,
      # Over what is beside the pane it is reached by nothing else.
      input: true,
      id: :row_pane_settings
    )
  end

  @doc "What of the panel is in sight, `{part, x, y, w, h, label, value}`, for the semantic layer."
  def names(%State{settings_open?: false}), do: []

  def names(%State{} = state) do
    layout = layout(state)
    look = theme(state)

    for row <- rows(state),
        bounds = Map.fetch!(layout.items, row.id),
        {part, b, label} <- [
          {{:setting, row.id}, %{bounds | height: Model.item_height(closed(row), look)},
           Model.display_label(row)}
          | choices(row, bounds, look)
        ],
        Dropdown.visible?(layout, b),
        do: {part, b.x, b.y, b.width, b.height, label, value(row)}
  end

  defp closed(%Model.Select{} = row), do: %{row | expanded?: false}
  defp closed(row), do: row

  defp value(%Model.Toggle{checked?: on?}), do: on?
  defp value(%{value: value}), do: value
  defp value(_item), do: nil

  defp choices(%Model.Segmented{} = row, bounds, look) do
    for {value, label, b} <- Dropdown.segment_bounds(row, bounds, look),
        do: {{:setting, {row.id, value}}, b, label}
  end

  defp choices(%Model.Select{} = row, bounds, look) do
    for {value, label, b} <- Dropdown.select_option_bounds(row, bounds, look),
        do: {{:setting, {row.id, value}}, b, label}
  end

  defp choices(_row, _bounds, _look), do: []
end
