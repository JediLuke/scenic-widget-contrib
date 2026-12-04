defmodule ScenicWidgets.DatePicker do
  @moduledoc """
  A date picker component for selecting dates.

  Displays a compact button showing the current date (or placeholder text).
  When clicked, shows a dropdown calendar for date selection.

  ## Usage

      DatePicker.add_to_graph(graph, %{
        frame: frame,
        id: :due_date,
        selected: ~D[2025-01-15],  # or nil
        placeholder: "Select due date"
      })

  ## Events

  Sends to parent:
  - `{:date_selected, id, %Date{}}` - When a date is selected
  - `{:date_cleared, id}` - When the date is cleared
  - `{:date_picker_closed, id}` - Whenever an open calendar closes, by any
    route: a day, Clear, Escape, a press outside, another key, or the host's
    `:close`. It comes before `:date_selected` or `:date_cleared`. Opening
    the calendar takes the keyboard from whatever had it, so a host that
    typed in a field before the press gives the field its keyboard back on
    this event; without it, a host learns of only two of the six routes.

  ## Input while open

  An open calendar captures the cursor and the keyboard, as a dropdown should:
  a click on a day never also reaches whatever is drawn underneath it, and a
  click outside only closes the calendar. Escape closes it and goes no
  further. Any other key closes it and is then delivered as if the calendar
  had not been there, so typing carries on.

  ## Input while closed

  A closed picker opens only on a press that the hit test gives to its
  button, so anything drawn over it (a modal's scrim, a field above it)
  keeps the press. It requests the cursor's position only, for hover.

  ## Colours

  `colors:` (optional) is a map whose keys replace the default colours, so a
  host with a theme of its own (a light one) can skin the picker; keys it
  leaves out keep their defaults, and a picker given none draws as it always
  has. The keys are those of `default_colors/0`: `:day_selected_text` is the
  chosen day's number, `:day_name_text` the weekday letters, and
  `:day_today_ring` an outline round today's cell (`nil`, the default, draws
  none). An update that carries `colors:` redraws in them.

  ## Font

  `font:` (optional) is a font name (`:ibm_plex_mono`) every text in the
  picker draws in, button and calendar; `font_size:` (optional) is the
  button text's size, so a host can match the controls beside the picker.
  A picker given neither draws in Scenic's default font at 13 px, as it
  always has. An update that carries either redraws in it.

  ## Closing from the host

  `put_child(scene, id, :close)` closes an open calendar and releases its
  capture, as a press outside would; on a closed picker it does nothing. A
  host sends it when something modal opens over the picker.
  """

  use Scenic.Component, has_children: false
  require Logger

  import Scenic.Primitives
  alias Scenic.Graph
  alias Widgex.Frame

  # Colors: the defaults; a host's `colors:` replaces any of them.
  @default_colors %{
    bg: {50, 50, 60},
    bg_hover: {60, 60, 75},
    bg_open: {55, 55, 68},
    border: {80, 80, 95},
    border_focus: {100, 150, 200},
    text: :white,
    text_muted: {150, 150, 150},
    dropdown_bg: {45, 48, 58},
    day_name_text: {150, 150, 150},
    day_bg: {55, 55, 65},
    day_hover: {70, 80, 100},
    day_selected: {80, 120, 180},
    day_selected_text: :white,
    day_today: {70, 130, 100},
    day_today_ring: nil,
    day_other_month: {40, 40, 45},
    day_other_month_text: {150, 150, 150},
    nav_btn: {60, 60, 70},
    nav_btn_hover: {75, 75, 90},
    clear_btn: {120, 60, 60},
    clear_btn_hover: {150, 70, 70},
    clear_btn_text: :white
  }

  # Layout
  @dropdown_width 240
  # Six week rows end at y=245; the Clear chip gets its own band below them.
  @dropdown_height 286
  @day_cell_size 30
  @header_height 35
  @grid_bottom @header_height + 20 + 6 * (@day_cell_size + 2)

  @day_names ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]

  # The button text's size when the host gives no `font_size:`.
  @default_font_size 13

  # Pressing a modifier on its own must not close an open calendar.
  @modifier_keys ~w(key_leftshift key_rightshift key_leftctrl key_rightctrl
                    key_leftalt key_rightalt key_capslock)a

  # ============================================================
  # Component Callbacks
  # ============================================================

  @impl Scenic.Component
  def validate(%{frame: %Frame{}, id: _} = data), do: {:ok, data}
  def validate(%{frame: %{size: size}, id: _} = data) do
    pin = Map.get(data.frame, :pin, {0, 0})
    frame = Frame.new(pin: pin, size: size)
    {:ok, %{data | frame: frame}}
  end
  def validate(data), do: {:error, "DatePicker requires frame and id. Got: #{inspect(data)}"}

  @doc "The colours a picker draws in when its host gives no `colors:`."
  def default_colors, do: @default_colors

  @doc false
  # `colors` with a host's `colors:` over them; keys it does not know are dropped.
  def merge_colors(colors, overrides) when is_map(overrides),
    do: Map.merge(colors, Map.take(overrides, Map.keys(@default_colors)))

  def merge_colors(colors, _overrides), do: colors

  @impl Scenic.Scene
  def init(scene, data, _opts) do
    # Handle both tuple and Dimensions struct for size
    {width, height} = case data.frame.size do
      %{width: w, height: h} -> {w, h}
      %{box: {w, h}} -> {w, h}
      {w, h} -> {w, h}
    end
    selected = Map.get(data, :selected)
    placeholder = Map.get(data, :placeholder, "Select date")
    # The host's "today": a Date, or a 0-arity function asked at each render
    # so an open picker rolls over at midnight. UTC is wrong for every user
    # east or west of Greenwich for part of each day.
    today = Map.get(data, :today, &Date.utc_today/0)

    state = %{
      id: data.id,
      width: width,
      height: height,
      selected: selected,
      placeholder: placeholder,
      open: false,
      hover: nil,  # :button, :prev, :next, :clear, or {:day, date}
      today: today,
      colors: merge_colors(@default_colors, Map.get(data, :colors)),
      font: Map.get(data, :font),
      font_size: Map.get(data, :font_size, @default_font_size),
      display_month: Date.beginning_of_month(selected || today(%{today: today}))
    }

    graph = render(state)

    scene =
      scene
      |> assign(state: state)
      |> push_graph(graph)

    # The press comes from the button's own `input:` (the hit test); asking
    # for every press as well would open it through anything drawn over it.
    request_input(scene, [:cursor_pos])

    {:ok, scene}
  end

  @impl Scenic.Scene
  def handle_update(data, _opts, scene) do
    # Called when parent pushes new data - update selected date without recreating
    state = scene.assigns.state
    new_selected = Map.get(data, :selected)
    today = Map.get(data, :today, state.today)
    colors = merge_colors(state.colors, Map.get(data, :colors))
    font = Map.get(data, :font, state.font)
    font_size = Map.get(data, :font_size, state.font_size)
    state = %{state | font: font, font_size: font_size}
    looks_changed? = colors != state.colors or scene.assigns.state != state

    cond do
      # A cleared selection shows today's month, not the one last browsed to:
      # a host that reuses one picker across records would otherwise open the
      # next record's calendar months away from today.
      new_selected != state.selected ->
        new_state = %{state |
          selected: new_selected,
          today: today,
          colors: colors,
          display_month: Date.beginning_of_month(new_selected || today(%{today: today}))
        }
        {:noreply, scene |> assign(state: new_state) |> push_graph(render(new_state))}

      # A new today alone moves the highlight, never the month being browsed;
      # new colours or a new font alone redraw in them.
      today != state.today or looks_changed? ->
        new_state = %{state | today: today, colors: colors}
        {:noreply, scene |> assign(state: new_state) |> push_graph(render(new_state))}

      true ->
        {:noreply, scene}
    end
  end

  @impl Scenic.Scene
  def handle_input({:cursor_button, {:btn_left, 1, _, {x, y}}}, _context, scene) do
    state = scene.assigns.state

    cond do
      # Click on main button - toggle dropdown
      not state.open and in_button?(x, y, state) ->
        :ok = capture_input(scene, [:cursor_button, :cursor_pos, :key])
        new_state = %{state | open: true}
        graph = render(new_state)
        {:noreply, scene |> assign(state: new_state) |> push_graph(graph)}

      # Dropdown is open - handle clicks inside
      state.open ->
        handle_dropdown_click(scene, state, x, y)

      true ->
        {:noreply, scene}
    end
  end

  def handle_input({:cursor_pos, {x, y}}, _context, scene) do
    state = scene.assigns.state
    new_hover = get_hover_target(x, y, state)

    if new_hover != state.hover do
      new_state = %{state | hover: new_hover}
      graph = render(new_state)
      {:noreply, scene |> assign(state: new_state) |> push_graph(graph)}
    else
      {:noreply, scene}
    end
  end

  def handle_input({:key, {key, 1, _mods}} = input, _context, %{assigns: %{state: %{open: true}}} = scene)
      when key not in @modifier_keys do
    scene = close(scene, scene.assigns.state)

    # Escape stops here. Anything else is passed on now that the capture is
    # released, so it reaches whoever would have had it.
    if key != :key_esc, do: Scenic.ViewPort.Input.send(scene.viewport, input)

    {:noreply, scene}
  end

  def handle_input(_input, _context, scene), do: {:noreply, scene}

  @impl Scenic.Scene
  def handle_put(:close, %{assigns: %{state: %{open: true} = state}} = scene),
    do: {:noreply, close(scene, state)}

  def handle_put(_value, scene), do: {:noreply, scene}

  defp close(scene, state) do
    :ok = release_input(scene)
    # Browsing is forgotten on close, so the next open shows the selection's
    # month, or today's: not the month left on screen last time.
    month = Date.beginning_of_month(state.selected || today(state))
    new_state = %{state | open: false, display_month: month}
    send_parent_event(scene, {:date_picker_closed, state.id})
    scene |> assign(state: new_state) |> push_graph(render(new_state))
  end

  # ============================================================
  # Click Handling
  # ============================================================

  defp handle_dropdown_click(scene, state, x, y) do
    dropdown_x = 0
    dropdown_y = state.height + 2

    local_x = x - dropdown_x
    local_y = y - dropdown_y

    cond do
      # Click outside dropdown - close it
      local_x < 0 or local_x > @dropdown_width or local_y < 0 or local_y > @dropdown_height ->
        {:noreply, close(scene, state)}

      # Previous month button
      local_x >= 10 and local_x <= 35 and local_y >= 8 and local_y <= 28 ->
        new_month = state.display_month |> Date.beginning_of_month() |> Date.add(-1) |> Date.beginning_of_month()
        new_state = %{state | display_month: new_month}
        graph = render(new_state)
        {:noreply, scene |> assign(state: new_state) |> push_graph(graph)}

      # Next month button
      local_x >= @dropdown_width - 35 and local_x <= @dropdown_width - 10 and local_y >= 8 and local_y <= 28 ->
        new_month = state.display_month |> Date.end_of_month() |> Date.add(1)
        new_state = %{state | display_month: new_month}
        graph = render(new_state)
        {:noreply, scene |> assign(state: new_state) |> push_graph(graph)}

      # Clear button (if date selected)
      state.selected != nil and local_x >= @dropdown_width - 60 and local_x <= @dropdown_width - 10 and
        local_y >= @dropdown_height - 30 and local_y <= @dropdown_height - 8 ->
        scene = close(scene, %{state | selected: nil})
        send_parent_event(scene, {:date_cleared, state.id})
        {:noreply, scene}

      # Day cell click
      local_y >= @header_height + 20 and local_y < @grid_bottom ->
        case get_day_at_position(local_x, local_y, state) do
          nil ->
            {:noreply, scene}
          date ->
            scene = close(scene, %{state | selected: date, display_month: Date.beginning_of_month(date)})
            send_parent_event(scene, {:date_selected, state.id, date})
            {:noreply, scene}
        end

      true ->
        {:noreply, scene}
    end
  end

  defp get_day_at_position(x, y, state) do
    grid_x = 10
    grid_y = @header_height + 20
    cell_spacing = 2

    col = trunc((x - grid_x) / (@day_cell_size + cell_spacing))
    row = trunc((y - grid_y) / (@day_cell_size + cell_spacing))

    if col >= 0 and col < 7 and row >= 0 and row < 6 do
      weeks = get_calendar_weeks(state.display_month)
      case Enum.at(weeks, row) do
        nil -> nil
        week ->
          case Enum.at(week, col) do
            {date, _in_month} -> date
            _ -> nil
          end
      end
    else
      nil
    end
  end

  # ============================================================
  # Hover Detection
  # ============================================================

  defp get_hover_target(x, y, state) do
    cond do
      not state.open and in_button?(x, y, state) ->
        :button

      state.open ->
        dropdown_x = 0
        dropdown_y = state.height + 2
        local_x = x - dropdown_x
        local_y = y - dropdown_y

        cond do
          local_x >= 10 and local_x <= 35 and local_y >= 8 and local_y <= 28 ->
            :prev

          local_x >= @dropdown_width - 35 and local_x <= @dropdown_width - 10 and local_y >= 8 and local_y <= 28 ->
            :next

          state.selected != nil and local_x >= @dropdown_width - 60 and local_y >= @dropdown_height - 30 ->
            :clear

          local_y >= @header_height + 20 and local_y < @grid_bottom ->
            case get_day_at_position(local_x, local_y, state) do
              nil -> nil
              date -> {:day, date}
            end

          true ->
            nil
        end

      true ->
        nil
    end
  end

  defp in_button?(x, y, state) do
    x >= 0 and x <= state.width and y >= 0 and y <= state.height
  end

  # ============================================================
  # Rendering
  # ============================================================

  @doc false
  # The whole graph for a state; public for the unit tests.
  def render(state) do
    # `font:` is an inherited style: given to the root it reaches every
    # text in the button and the calendar.
    state
    |> graph_styles()
    |> Graph.build()
    |> render_button(state)
    |> maybe_render_dropdown(state)
  end

  defp render_button(graph, state) do
    c = state.colors

    bg = cond do
      state.open -> c.bg_open
      state.hover == :button -> c.bg_hover
      true -> c.bg
    end

    border = if state.open, do: c.border_focus, else: c.border

    display_text = if state.selected do
      Calendar.strftime(state.selected, "%b %d, %Y")
    else
      state.placeholder
    end

    text_color = if state.selected, do: c.text, else: c.text_muted

    graph
    |> rrect({state.width, state.height, 4},
      fill: bg,
      stroke: {1, border}
    )
    # The hit target: square-cornered, so a press on the button's corner
    # (where a rounded rect's own test says "outside") still opens it.
    |> rect({state.width, state.height},
      fill: :clear,
      id: :date_picker_button,
      input: [:cursor_button]
    )
    |> text(display_text,
      translate: {10, button_baseline(state)},
      fill: text_color,
      font_size: state.font_size
    )
    # Dropdown arrow
    |> triangle({{state.width - 20, state.height / 2 - 3},
                 {state.width - 10, state.height / 2 - 3},
                 {state.width - 15, state.height / 2 + 3}},
      fill: c.text_muted
    )
  end

  defp graph_styles(%{font: nil}), do: []
  defp graph_styles(%{font: font}), do: [font: font]

  # The button text's baseline: centred for the font size (13 px sits 5 px
  # below the middle, as it always has).
  defp button_baseline(%{height: height, font_size: size}), do: height / 2 + round(size * 0.38)

  defp today(%{today: %Date{} = date}), do: date
  defp today(%{today: fun}) when is_function(fun, 0), do: fun.()
  defp today(_state), do: Date.utc_today()

  defp maybe_render_dropdown(graph, %{open: false}), do: graph
  defp maybe_render_dropdown(graph, state) do
    dropdown_y = state.height + 2
    today = today(state)
    month_name = Calendar.strftime(state.display_month, "%B %Y")
    c = state.colors

    graph
    |> group(fn g ->
      g
      # Background
      |> rrect({@dropdown_width, @dropdown_height, 6},
        fill: c.dropdown_bg,
        stroke: {1, c.border}
      )
      # Header with month/year and nav
      |> render_nav_button(10, 8, "<", state.hover == :prev, c)
      |> text(month_name,
        translate: {@dropdown_width / 2 - String.length(month_name) * 4, 25},
        fill: c.text,
        font_size: 14
      )
      |> render_nav_button(@dropdown_width - 35, 8, ">", state.hover == :next, c)
      # Day names header
      |> render_day_names(c)
      # Calendar grid
      |> render_calendar_grid(state, today)
      # Clear button (if date selected)
      |> maybe_render_clear_button(state)
    end, translate: {0, dropdown_y})
  end

  defp render_nav_button(graph, x, y, label, is_hover, c) do
    bg = if is_hover, do: c.nav_btn_hover, else: c.nav_btn

    graph
    |> rrect({25, 20, 3}, fill: bg, translate: {x, y})
    |> text(label, translate: {x + 9, y + 15}, fill: c.text, font_size: 14)
  end

  defp render_day_names(graph, c) do
    @day_names
    |> Enum.with_index()
    |> Enum.reduce(graph, fn {name, idx}, g ->
      x = 10 + idx * (@day_cell_size + 2) + 5
      text(g, name, translate: {x, @header_height + 12}, fill: c.day_name_text, font_size: 10)
    end)
  end

  defp render_calendar_grid(graph, state, today) do
    weeks = get_calendar_weeks(state.display_month)
    grid_y = @header_height + 20

    weeks
    |> Enum.with_index()
    |> Enum.reduce(graph, fn {week, row_idx}, week_g ->
      week
      |> Enum.with_index()
      |> Enum.reduce(week_g, fn {{date, in_month}, col_idx}, day_g ->
        x = 10 + col_idx * (@day_cell_size + 2)
        y = grid_y + row_idx * (@day_cell_size + 2)

        render_day_cell(day_g, date, x, y, in_month, state, today)
      end)
    end)
  end

  defp render_day_cell(graph, date, x, y, in_month, state, today) do
    is_selected = date == state.selected
    is_today = date == today
    is_hovered = state.hover == {:day, date}

    c = state.colors

    bg = cond do
      is_selected -> c.day_selected
      is_today -> c.day_today
      is_hovered and in_month -> c.day_hover
      in_month -> c.day_bg
      true -> c.day_other_month
    end

    text_color = cond do
      is_selected and in_month -> c.day_selected_text
      in_month -> c.text
      true -> c.day_other_month_text
    end

    graph
    |> rrect({@day_cell_size, @day_cell_size, 3}, fill: bg, translate: {x, y})
    |> maybe_today_ring(is_today and not is_selected, c.day_today_ring, x, y)
    |> text(Integer.to_string(date.day),
      translate: {x + (if date.day < 10, do: 11, else: 7), y + 20},
      fill: text_color,
      font_size: 12
    )
  end

  defp maybe_today_ring(graph, true, ring, x, y) when not is_nil(ring) do
    rrect(graph, {@day_cell_size - 2, @day_cell_size - 2, 3},
      stroke: {1, ring},
      translate: {x + 1, y + 1}
    )
  end

  defp maybe_today_ring(graph, _today?, _ring, _x, _y), do: graph

  defp maybe_render_clear_button(graph, %{selected: nil}), do: graph
  defp maybe_render_clear_button(graph, state) do
    c = state.colors
    bg = if state.hover == :clear, do: c.clear_btn_hover, else: c.clear_btn
    y = @dropdown_height - 30

    graph
    |> rrect({50, 22, 3}, fill: bg, translate: {@dropdown_width - 60, y})
    |> text("Clear", translate: {@dropdown_width - 50, y + 15}, fill: c.clear_btn_text, font_size: 11)
  end

  # ============================================================
  # Calendar Helpers
  # ============================================================

  defp get_calendar_weeks(first_of_month) do
    # Day of week for first day (1=Monday, 7=Sunday in Elixir)
    first_dow = Date.day_of_week(first_of_month)
    # Convert to Sunday-start (0=Sunday, 6=Saturday)
    days_before = rem(first_dow, 7)

    # Start from the Sunday of the first week
    start_date = Date.add(first_of_month, -days_before)
    current_month = first_of_month.month

    0..41
    |> Enum.map(fn offset ->
      date = Date.add(start_date, offset)
      in_month = date.month == current_month
      {date, in_month}
    end)
    |> Enum.chunk_every(7)
  end

end
