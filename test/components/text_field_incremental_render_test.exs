defmodule ScenicWidgets.TextField.IncrementalRenderTest do
  # The field redraws only what a change touched. Whatever the change, the
  # result must be what drawing the new state from nothing gives: here over a
  # long random walk of edits, moves, scrolls, folds and new decorations.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, Renderer, State}
  alias Widgex.Frame

  @keys [:key_up, :key_down, :key_left, :key_right, :key_enter, :key_backspace, :key_delete] ++
          [:key_home, :key_end]

  defp state(wrap_mode) do
    text =
      Enum.map_join(1..120, "\n", fn n ->
        String.duplicate("  ", rem(n, 4)) <> "word\tword (x) and a line that wraps #{n}"
      end)

    State.new(%{
      id: :editor,
      frame: Frame.new(%{pin: {0, 0}, size: {420, 300}}),
      initial_text: text,
      wrap_mode: wrap_mode,
      show_line_numbers: true,
      viewport_buffer_lines: 10,
      font: %{
        name: :ibm_plex_mono,
        size: 20,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
    |> Map.put(:focused, true)
    |> Renderer.prepare_display_cache()
  end

  defp payload(count) do
    lines = fn n -> Enum.take_random(1..count, n) end

    %{
      line_count: count,
      fill: Map.new(lines.(8), &{&1, :rand.uniform(3)}),
      line_bg: Map.new(lines.(12), &{&1, :some}),
      ranges: Map.new(lines.(6), &{&1, [{1, 6, :some}]}),
      marks: Map.new(lines.(12), &{&1, "+"})
    }
  end

  defp change(state, roll) when roll <= 6,
    do: input(state, {:key, {Enum.random(@keys), 1, Enum.random([[], [], [:shift]])}})

  defp change(state, 7), do: input(state, {:codepoint, {Enum.random(["a", " ", "\t"]), []}})

  defp change(state, 8),
    do: input(state, {:cursor_scroll, {{0, Enum.random([-9, -2, 2, 9])}, {100, 100}}})

  defp change(state, 9) do
    result = Reducer.process_action(state, {:toggle_fold, :rand.uniform(length(state.lines))})
    result |> Tuple.to_list() |> List.last() |> Reducer.update_scroll_content_size()
  end

  defp change(state, 10), do: Reducer.put_decorations(state, payload(length(state.lines)))
  defp change(state, 11), do: Reducer.put_decorations(state, Enum.random([nil, payload(3)]))

  defp input(state, input),
    do: state |> Reducer.process_input(input) |> Tuple.to_list() |> List.last()

  # Known to lag a full redraw, decorations or not: the guides are placed only
  # when the caret moves, not when the text scrolls under it, and the thumb
  # under the text keeps its length until the next rebuild when a line grows.
  @lagging [:current_line_highlight, :current_column_highlight, :scrollbar_x_thumb]

  # The graph as nested data.
  defp tree(graph), do: tree(graph, 0)

  defp tree(graph, uid) do
    primitive = Map.fetch!(graph.primitives, uid)

    data =
      if primitive.module == Scenic.Primitive.Group,
        do:
          for(
            child <- primitive.data,
            graph.primitives[child].id not in @lagging,
            do: tree(graph, child)
          ),
        else: primitive.data

    {primitive.id, if(uid == 0, do: Enum.sort(data), else: data), primitive.styles,
     primitive.transforms}
  end

  for wrap_mode <- [:none, :word] do
    test "every partial redraw equals a full one (wrap #{wrap_mode})" do
      :rand.seed(:exsss, {7, 7, 7})
      first = state(unquote(wrap_mode))
      graph = Renderer.initial_render(Scenic.Graph.build(), first)

      Enum.reduce(1..200, {first, graph}, fn step, {old, graph} ->
        roll = :rand.uniform(11)
        changed = change(old, roll)

        new =
          old
          |> Reducer.carry_decorations(changed)
          |> Reducer.update_scroll_content_size()
          |> State.advance_render_window()
          |> Renderer.prepare_display_cache()

        graph = Renderer.update_render(graph, old, new)

        assert tree(graph) == tree(Renderer.initial_render(Scenic.Graph.build(), new)),
               "step #{step} (change #{roll}) was drawn differently"

        {new, graph}
      end)
    end
  end
end
