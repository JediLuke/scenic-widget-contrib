defmodule ScenicWidgets.OverviewStrip do
  @moduledoc """
  A narrow strip, for beside a scrollbar, with a coloured mark wherever something
  is in the whole of a long document. A click goes to the nearest one.

  What is marked is published on a `Scenic.PubSub` source, so the host scene has
  no part in keeping the strip up to date:

      %{
        rows: 1200,                        # how long the document is, in rows
        marks: [                           # in order, not overlapping
          %{row: 40, rows: 3, kind: :added, value: 38}
        ]
      } | nil

  A mark with `narrow?: true` is drawn half as wide, for a kind that is to be told
  from the others by more than its colour.

  ## Data

      %{
        frame:  %Widgex.Frame{},
        row_height: pixels,                # of a row of the document
        source: atom,
        colors: %{background: color, border: color, marks: %{kind => color}}
      }

  The host names the kinds, and gives each a colour. A document that does not fill
  the strip at `row_height` is not stretched to: its marks are beside its rows.

  ## Events

    * `{:overview_clicked, id, value}` - the `value` of the mark nearest to where
      the strip was pressed

  The host can put `{:update, %{frame: _, row_height: _, colors: _}}`.
  """
  use Scenic.Component, has_children: false

  alias Scenic.Graph
  import Scenic.Primitives

  # However little of the document a mark is.
  @least_height 3.0

  # What the host may change of a strip that is there.
  @given [:frame, :row_height, :colors]

  @impl Scenic.Component
  def validate(
        %{frame: %Widgex.Frame{}, row_height: height, source: source, colors: %{marks: %{}}} =
          data
      )
      when is_atom(source) and source != nil and is_number(height),
      do: {:ok, data}

  def validate(data),
    do:
      {:error,
       "OverviewStrip requires :frame, :row_height, :source and :colors, got: #{inspect(data)}"}

  @impl Scenic.Scene
  def init(scene, %{frame: frame, row_height: height, source: source, colors: colors}, opts) do
    scene =
      assign(scene,
        id: opts[:id],
        frame: frame,
        row_height: height,
        source: source,
        colors: colors,
        overview: Scenic.PubSub.get(source),
        ticks: []
      )

    Scenic.PubSub.subscribe(source)
    {:ok, draw(scene)}
  end

  @impl Scenic.Scene
  def handle_update(%{source: source} = data, _opts, %{assigns: %{source: source}} = scene),
    do: {:noreply, update(scene, Map.take(data, @given))}

  @impl Scenic.Scene
  def handle_put({:update, %{frame: _, row_height: _, colors: _} = changes}, scene),
    do: {:noreply, update(scene, changes)}

  @impl GenServer
  def handle_info(
        {{Scenic.PubSub, :data}, {source, overview, _ts}},
        %{assigns: %{source: source}} = scene
      ) do
    ticks = ticks(overview, scene.assigns.frame.size.height, scene.assigns.row_height)
    drawn = Enum.map(scene.assigns.ticks, &Map.delete(&1, :value))
    scene = assign(scene, overview: overview)

    # A line typed above a mark changes what it stands for, and often not where
    # it is drawn.
    if Enum.map(ticks, &Map.delete(&1, :value)) == drawn,
      do: {:noreply, assign(scene, ticks: ticks)},
      else: {:noreply, draw(scene)}
  end

  def handle_info({{Scenic.PubSub, :registered}, _}, scene), do: {:noreply, scene}
  def handle_info({{Scenic.PubSub, :unregistered}, _}, scene), do: {:noreply, scene}

  @impl Scenic.Scene
  def handle_input({:cursor_button, {:btn_left, 1, _mods, {_x, y}}}, :overview_strip, scene) do
    case nearest(scene.assigns.ticks, y) do
      nil -> :ok
      tick -> send_parent_event(scene, {:overview_clicked, scene.assigns.id, tick.value})
    end

    {:noreply, scene}
  end

  # The other buttons, the release, and the pointer passing over.
  def handle_input(_input, _context, scene), do: {:noreply, scene}

  @doc """
  Where the marks are drawn on a strip `height` pixels high, for a document with
  rows of `row_height`: `top` and `bottom`,
  with the mark's `kind` and `value`. One that would lie under those before it is
  left out, so there are no more than there are pixels.
  """
  def ticks(nil, _height, _row_height), do: []

  def ticks(%{marks: []}, _height, _row_height), do: []

  def ticks(%{rows: rows, marks: marks}, height, row_height) do
    row_height = min(height / rows, row_height)

    {ticks, _bottom} =
      Enum.flat_map_reduce(marks, 0.0, fn mark, drawn_to ->
        top = min((mark.row - 1) * row_height, height - @least_height)
        bottom = max((mark.row - 1 + mark.rows) * row_height, top + @least_height)
        top = max(top, drawn_to)

        tick = %{
          top: top,
          bottom: bottom,
          kind: mark.kind,
          value: mark.value,
          narrow?: Map.get(mark, :narrow?, false)
        }

        if bottom - top >= 1, do: {[tick], bottom}, else: {[], drawn_to}
      end)

    ticks
  end

  @doc "The tick nearest to `y`, or nil if there are none."
  def nearest([], _y), do: nil
  def nearest(ticks, y), do: Enum.min_by(ticks, &max(max(&1.top - y, y - &1.bottom), 0))

  defp update(scene, changes) do
    if Map.take(scene.assigns, @given) == changes,
      do: scene,
      else: scene |> assign(Map.to_list(changes)) |> draw()
  end

  defp draw(%{assigns: %{frame: %{size: size}, colors: colors} = assigns} = scene) do
    ticks = ticks(assigns.overview, size.height, assigns.row_height)

    graph =
      Graph.build()
      |> rect({size.width, size.height},
        id: :overview_strip,
        fill: colors.background,
        input: [:cursor_button]
      )
      |> line({{0, 0}, {0, size.height}}, stroke: {1, colors.border})

    graph =
      Enum.reduce(ticks, graph, fn tick, graph ->
        width = if tick.narrow?, do: (size.width - 5) / 2, else: size.width - 5

        rect(graph, {width, tick.bottom - tick.top},
          fill: Map.fetch!(colors.marks, tick.kind),
          translate: {3, tick.top}
        )
      end)

    scene |> assign(ticks: ticks, graph: graph) |> push_graph(graph)
  end
end
