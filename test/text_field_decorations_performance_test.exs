defmodule ScenicWidgets.TextFieldDecorationsPerformanceTest do
  # What row decorations cost in a 5,000-line document with 80 decorated
  # places, against the same field without them. Samples are interleaved: the
  # same state measured twice minutes apart can differ by a third. The limits
  # are loose, for slow machines; `PERF=1` prints the numbers.
  use ExUnit.Case, async: false

  alias Scenic.Graph
  alias ScenicWidgets.TextField.{Reducer, Renderer, State}
  alias Widgex.Frame

  @line_count 5_000
  @places 80
  @scroll_events 1_000

  defp state(wrap_mode) do
    text =
      Enum.map_join(1..@line_count, "\n", fn n ->
        String.duplicate("  ", rem(n, 4)) <>
          "line #{n}: the quick brown fox jumps over the lazy dog and keeps on running"
      end)

    State.new(%{
      id: :perf,
      frame: Frame.new(pin: {0, 0}, size: {700, 720}),
      initial_text: text,
      wrap_mode: wrap_mode,
      show_line_numbers: true,
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
    |> Map.put(:focused, true)
    |> Reducer.update_scroll_content_size()
    |> Renderer.prepare_display_cache()
  end

  defp payload(filler_rows) do
    step = div(@line_count, @places)
    starts = Enum.map(1..@places, &(&1 * step - 40))

    %{
      line_count: @line_count,
      fill: Map.new(starts, &{&1, filler_rows}),
      line_bg: for(s <- starts, l <- (s + 1)..(s + 3), into: %{}, do: {l, :some}),
      ranges: Map.new(starts, &{&1 + 1, [{4, 12, :some}, {20, 26, :some}]}),
      marks: for(s <- starts, l <- (s + 1)..(s + 2), into: %{}, do: {l, "~"})
    }
  end

  defp decorate(state, filler_rows),
    do: state |> Reducer.put_decorations(payload(filler_rows)) |> Renderer.prepare_display_cache()

  # What a store's snapshot of one edit costs the field.
  defp keystroke(old_state, graph, new_lines) do
    new_state =
      old_state
      |> Reducer.carry_decorations(%{old_state | lines: new_lines})
      |> Reducer.update_scroll_content_size()
      |> State.advance_render_window()
      |> Renderer.prepare_display_cache()

    Renderer.update_render(graph, old_state, new_state)
  end

  defp scroll(state, graph) do
    Enum.reduce(1..@scroll_events, {graph, state}, fn _, {graph, old_state} ->
      {:noop, new_state} =
        Reducer.process_input(old_state, {:cursor_scroll, {{0, -12}, {300, 300}}})

      {Renderer.update_render(graph, old_state, new_state), new_state}
    end)
  end

  # {median_ms, median_ms} of two functions, their samples taken in turn.
  defp compare(plain, decorated, runs) do
    samples = for _ <- 1..runs, do: [time(plain), time(decorated)]

    [a, b] =
      Enum.zip_with(samples, fn column -> column |> Enum.sort() |> Enum.at(div(runs, 2)) end)

    {a / 1000, b / 1000}
  end

  # In a process with room enough never to collect garbage: a collection takes
  # 5 ms here, and whether one falls inside a 7 ms sample is chance.
  defp time(fun) do
    test = self()

    :erlang.spawn_opt(
      fn ->
        fun.()
        :erlang.garbage_collect()
        send(test, {:micros, elem(:timer.tc(fun), 0)})
      end,
      [:link, min_heap_size: 60_000_000]
    )

    receive do: ({:micros, micros} -> micros)
  end

  defp report(label, {plain, decorated}) do
    if System.get_env("PERF"),
      do:
        IO.puts(
          "PERF #{label}: #{Float.round(plain, 2)} ms plain, #{Float.round(decorated, 2)} ms decorated"
        )

    {plain, decorated}
  end

  for wrap_mode <- [:none, :word] do
    test "decorations add next to nothing to a key, Enter or a wheel event (wrap #{wrap_mode})" do
      plain = state(unquote(wrap_mode))
      decorated = decorate(plain, 3)

      [plain_graph, graph] =
        for s <- [plain, decorated], do: Renderer.initial_render(Graph.build(), s)

      typed = List.update_at(plain.lines, 20, &(&1 <> "x"))
      entered = List.insert_at(plain.lines, 20, "")

      for {label, lines} <- [{"a character typed", typed}, {"Enter above them all", entered}] do
        {without, with_them} =
          report(
            "wrap=#{unquote(wrap_mode)}, #{label}",
            compare(
              fn -> keystroke(plain, plain_graph, lines) end,
              fn -> keystroke(decorated, graph, lines) end,
              21
            )
          )

        assert with_them < without * 2 + 10
      end

      {without, with_them} =
        report(
          "wrap=#{unquote(wrap_mode)}, #{@scroll_events} wheel events",
          compare(fn -> scroll(plain, plain_graph) end, fn -> scroll(decorated, graph) end, 3)
        )

      assert with_them < without * 2 + 200

      {_, arrival} =
        report(
          "wrap=#{unquote(wrap_mode)}, a new payload with other filler",
          compare(
            fn -> :ok end,
            fn ->
              new_state = decorated |> decorate(4) |> State.advance_render_window()
              Renderer.update_render(graph, decorated, new_state)
            end,
            21
          )
        )

      assert arrival < 200

      if System.get_env("PERF") do
        IO.puts(
          "PERF wrap=#{unquote(wrap_mode)}, primitives: #{map_size(plain_graph.primitives)} plain, " <>
            "#{map_size(graph.primitives)} decorated"
        )
      end
    end
  end
end
