defmodule ScenicWidgets.MarginActions do
  @moduledoc """
  A strip beside a document with buttons for each marked run of its rows: to do
  something with that part of it. The run is coloured across the strip, and its
  buttons stay in sight for as long as any of it is.

  What is marked is published on a `Scenic.PubSub` source, of the same shape as
  `ScenicWidgets.OverviewStrip` takes, so the host scene has no part in it:

      %{rows: 1200, marks: [%{row: 40, rows: 3, kind: :added, value: 38}]} | nil

  How far the document is scrolled the host does tell it, by passing on what a
  `TextField` with a `scroll_link` reports.

  ## Data

      %{
        frame:  %Widgex.Frame{},
        row_height: pixels,
        top: pixels,                            # above the first row
        font: :ibm_plex_mono,                   # of the labels
        source: atom,
        actions: [%{id: :stage, label: "+"}],   # side by side, equally wide
        colors: %{background: _, border: _, button: _, hover: _, text: _,
                  marks: %{kind => color}}
      }

  ## Events

    * `{:margin_action, id, action_id, value}` - a button of the mark with `value`

  The host can put `{:scroll_to, %{offset_y: y}}`, and `{:update, changes}` with
  all of the above but `source`. A button's name in the semantic layer is
  `{:margin_action, action_id, value}`.
  """
  use Scenic.Component, has_children: false

  alias Scenic.Graph
  import Scenic.Primitives

  # What the host may change of a strip that is there.
  @given [:frame, :row_height, :top, :font, :actions, :colors]
  @gap 2

  @impl Scenic.Component
  def validate(
        %{
          frame: %Widgex.Frame{},
          row_height: height,
          top: top,
          font: font,
          source: source,
          actions: [_ | _],
          colors: %{marks: %{}}
        } = data
      )
      when is_atom(source) and source != nil and is_number(height) and is_number(top) and
             is_atom(font),
      do: {:ok, data}

  def validate(data),
    do:
      {:error,
       "MarginActions requires :frame, :row_height, :top, :font, :source, :actions and :colors, " <>
         "got: #{inspect(data)}"}

  @impl Scenic.Scene
  def init(scene, %{source: source} = data, opts) do
    scene =
      scene
      |> assign(data |> Map.take(@given) |> Map.to_list())
      |> assign(
        id: opts[:id],
        source: source,
        marked: Scenic.PubSub.get(source),
        offset: 0,
        placed: [],
        hovered: nil
      )

    Scenic.PubSub.subscribe(source)
    {:ok, draw(scene)}
  end

  @impl Scenic.Scene
  def handle_update(%{source: source} = data, _opts, %{assigns: %{source: source}} = scene),
    do: {:noreply, update(scene, Map.take(data, @given))}

  @impl Scenic.Scene
  def handle_put({:scroll_to, %{offset_y: same}}, %{assigns: %{offset: same}} = scene),
    do: {:noreply, scene}

  def handle_put({:scroll_to, %{offset_y: offset}}, scene),
    do: {:noreply, scene |> assign(offset: offset) |> redraw()}

  def handle_put({:update, changes}, scene) when is_map(changes),
    do: {:noreply, update(scene, Map.take(changes, @given))}

  @impl GenServer
  def handle_info(
        {{Scenic.PubSub, :data}, {source, marked, _ts}},
        %{assigns: %{source: source}} = scene
      ),
      do: {:noreply, scene |> assign(marked: marked) |> redraw()}

  def handle_info({{Scenic.PubSub, :registered}, _}, scene), do: {:noreply, scene}
  def handle_info({{Scenic.PubSub, :unregistered}, _}, scene), do: {:noreply, scene}

  @impl Scenic.Scene
  def handle_input({:cursor_button, {:btn_left, 1, _mods, at}}, :margin_actions, scene) do
    with {action, value} <- button_at(scene.assigns, at),
         do: send_parent_event(scene, {:margin_action, scene.assigns.id, action, value})

    {:noreply, scene}
  end

  def handle_input({:cursor_pos, at}, :margin_actions, scene),
    do: {:noreply, hover(scene, button_at(scene.assigns, at))}

  def handle_input({:cursor_leave, _at}, :margin_actions, scene),
    do: {:noreply, hover(scene, nil)}

  # The other buttons, and the release.
  def handle_input(_input, _context, scene), do: {:noreply, scene}

  @doc """
  The marks in sight on a strip `height` pixels high beside a document with rows of
  `row_height`, scrolled down by `offset`: from `top` to `bottom`, with the
  buttons `at` the first row in sight.
  """
  def placed(nil, _height, _row_height, _offset), do: []

  def placed(%{marks: marks}, height, row_height, offset) do
    for mark <- marks,
        top = (mark.row - 1) * row_height - offset,
        bottom = top + mark.rows * row_height,
        bottom > 0 and top < height,
        do: %{
          top: top,
          bottom: bottom,
          at: min(max(top, 0), bottom - row_height),
          kind: mark.kind,
          value: mark.value
        }
  end

  defp button_at(%{placed: placed, row_height: height, actions: actions, frame: frame}, {x, y}) do
    case Enum.find(placed, &(y >= &1.at and y < &1.at + height)) do
      nil ->
        nil

      %{value: value} ->
        column = trunc(x / (frame.size.width / length(actions)))
        %{id: id} = Enum.at(actions, min(max(column, 0), length(actions) - 1))
        {id, value}
    end
  end

  defp hover(%{assigns: %{hovered: same}} = scene, same), do: scene
  defp hover(scene, hovered), do: scene |> assign(hovered: hovered) |> draw()

  defp update(scene, changes) do
    if Map.take(scene.assigns, @given) == changes,
      do: scene,
      else: scene |> assign(Map.to_list(changes)) |> draw()
  end

  # Something else may be under the pointer now, or the same with another value.
  defp redraw(%{assigns: assigns} = scene) do
    placed = placed(assigns)
    if placed == assigns.placed, do: scene, else: scene |> assign(hovered: nil) |> draw()
  end

  defp placed(assigns),
    do:
      placed(
        assigns.marked,
        assigns.frame.size.height,
        assigns.row_height,
        assigns.offset - assigns.top
      )

  defp draw(%{assigns: %{frame: %{size: size}, colors: colors} = assigns} = scene) do
    placed = placed(assigns)

    # Runs reach above and below the strip.
    graph =
      Graph.build(scissor: {size.width, size.height})
      |> rect({size.width, size.height},
        id: :margin_actions,
        fill: colors.background,
        input: [:cursor_button, :cursor_pos]
      )

    graph = Enum.reduce(placed, graph, &draw_mark(&2, &1, assigns))

    graph =
      Enum.reduce([0, size.width], graph, fn x, graph ->
        line(graph, {{x, 0}, {x, size.height}}, stroke: {1, colors.border})
      end)

    scene |> assign(placed: placed, graph: graph) |> push_graph(graph)
  end

  defp draw_mark(graph, mark, %{frame: %{size: size}, colors: colors} = assigns) do
    width = size.width / length(assigns.actions)
    height = assigns.row_height

    graph =
      rect(graph, {size.width, mark.bottom - mark.top},
        fill: Map.fetch!(colors.marks, mark.kind),
        translate: {0, mark.top}
      )

    assigns.actions
    |> Enum.with_index()
    |> Enum.reduce(graph, fn {action, index}, graph ->
      lit? = assigns.hovered == {action.id, mark.value}
      left = index * width

      graph
      |> rrect({width - 2 * @gap, height - @gap, 3},
        id: {:margin_action, action.id, mark.value},
        fill: if(lit?, do: colors.hover, else: colors.button),
        translate: {left + @gap, mark.at + @gap / 2}
      )
      |> text(action.label,
        fill: colors.text,
        font: assigns.font,
        font_size: height * 0.8,
        text_align: :center,
        text_base: :middle,
        translate: {left + width / 2, mark.at + height / 2}
      )
    end)
  end
end
