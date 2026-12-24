defmodule ScenicWidgets.TextField.RowButtons do
  @moduledoc """
  Buttons over the text for marked runs of rows, at the right of the view: to do
  something with that run. They float on the row above the run, as a tab on it, and
  stay in sight for as long as any of the run is.

  What is marked a host publishes on the field's `button_source`, in the shape that
  `ScenicWidgets.OverviewStrip` takes, with the buttons each has:

      %{marks: [%{row: 40, rows: 3, kind: :added, value: 38, actions: [:stage]}]} | nil

  `value` is what a mark goes by, or its `key` where two may have the same value.
  Rows are those of the display, filler counted: a field that wraps or folds has
  other ones, and must not be given any.

  The field's `button_styles` say how they look:

      %{
        labels: %{stage: {"Stage", "+"}},      # and what it is where there is no room
        tags: %{staged: "Staged"},             # optional: a word before the buttons
        background: _, hover: _, text: _,
        kinds: %{added: color}                 # the edge, by the kind of the mark
      }

  A press on one is `{:row_button, field_id, action, key}` to the parent, and nothing
  else: the caret and the keyboard stay where they are. Its name in the semantic layer
  is `{:row_button, action, key}`.
  """

  alias Scenic.{Graph, Primitives}
  alias ScenicWidgets.TextField.{Renderer, State}

  # Clear of the vertical scrollbar.
  @right 18
  @gap 6

  @doc """
  The marks in sight that have buttons: `y` is where those are, in the field, and
  `buttons` has each with its `x` and `width`.
  """
  def placed(%State{buttons: nil}), do: []

  def placed(%State{buttons: %{marks: marks}} = state) do
    ends = MapSet.new(marks, &(&1.row + &1.rows - 1))
    height = State.line_height(state)

    for %{actions: [_ | _]} = mark <- marks,
        top = Renderer.rows_top() + (mark.row - 1) * height - state.scroll.offset_y,
        bottom = top + mark.rows * height,
        bottom > 0 and top < state.frame.size.height do
      # Not over the end of another run, whose they would seem to be.
      above? = top >= height and not MapSet.member?(ends, mark.row - 1)
      y = if above?, do: top - height, else: min(max(top, 0), bottom - height)
      {tag, buttons} = laid_out(mark, state)

      %{
        key: Map.get(mark, :key, mark.value),
        value: mark.value,
        kind: mark.kind,
        top: top,
        y: y,
        tag: tag,
        buttons: buttons
      }
    end
  end

  @doc "The button at a point of the field, as `{action, key}`, or nil."
  def at(%State{buttons: nil}, _coords), do: nil

  def at(%State{} = state, {x, y}) do
    height = State.line_height(state)

    Enum.find_value(placed(state), fn placed ->
      y >= placed.y and y < placed.y + height and
        Enum.find_value(placed.buttons, fn button ->
          if x >= button.x and x < button.x + button.width, do: {button.id, placed.key}
        end)
    end) || nil
  end

  @doc "The graph with the buttons there are now, over all that is in it."
  def render(%Graph{} = graph, %State{} = state) do
    graph = Graph.delete(graph, :row_buttons)

    case placed(state) do
      [] ->
        graph

      placed ->
        Primitives.group(
          graph,
          fn graph -> Enum.reduce(placed, graph, &draw(&2, &1, state)) end,
          id: :row_buttons,
          scissor: {state.frame.size.width, state.frame.size.height}
        )
    end
  end

  # From the right edge to the left; short where they would take half the view.
  defp laid_out(mark, %State{button_styles: styles} = state) do
    long = Enum.map(mark.actions, &{&1, styles.labels |> Map.fetch!(&1) |> elem(0)})
    tag = Map.get(Map.get(styles, :tags, %{}), mark.kind)
    words = Enum.map(long, &elem(&1, 1)) ++ List.wrap(tag)

    if Enum.sum(Enum.map(words, &(width(&1, state) + @gap))) <= state.frame.size.width / 2,
      do: from_right(long, tag, state),
      else:
        mark.actions
        |> Enum.map(&{&1, styles.labels |> Map.fetch!(&1) |> elem(1)})
        |> from_right(nil, state)
  end

  defp from_right(labels, tag, state) do
    {buttons, left} =
      labels
      |> Enum.reverse()
      |> Enum.map_reduce(state.frame.size.width - @right, fn {id, label}, right ->
        width = width(label, state)
        {%{id: id, label: label, x: right - width, width: width}, right - width - @gap}
      end)

    tag = if tag, do: %{label: tag, x: left - width(tag, state), width: width(tag, state)}
    {tag, Enum.reverse(buttons)}
  end

  defp font_size(state), do: max(State.line_height(state) * 0.6, 9)

  # The field's own font, all of whose letters are equally wide.
  defp width(label, state),
    do:
      String.length(label) * State.char_width(state) * font_size(state) / state.font.size +
        font_size(state)

  defp draw(graph, placed, %State{button_styles: styles} = state) do
    edge = Map.fetch!(styles.kinds, placed.kind)

    graph =
      if placed.tag,
        do: draw_label(graph, placed.tag, placed.y, styles.background, edge, [], state),
        else: graph

    Enum.reduce(placed.buttons, graph, fn button, graph ->
      name = {button.id, placed.key}
      fill = if state.button_hover == name, do: styles.hover, else: styles.background
      opts = [id: {:row_button, button.id, placed.key}, stroke: {1, edge}]
      draw_label(graph, button, placed.y, fill, styles.text, opts, state)
    end)
  end

  defp draw_label(graph, %{label: label, x: x, width: width}, y, fill, color, opts, state) do
    height = State.line_height(state)

    graph
    |> Primitives.rrect(
      {width, height - 3, 4},
      [fill: fill, translate: {x, y + 1.5}] ++ opts
    )
    |> Primitives.text(label,
      fill: color,
      font: state.font.name,
      font_size: font_size(state),
      text_align: :center,
      text_base: :middle,
      translate: {x + width / 2, y + height / 2}
    )
  end
end
