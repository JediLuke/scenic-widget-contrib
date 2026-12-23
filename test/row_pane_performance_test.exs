defmodule ScenicWidgets.RowPanePerformanceTest do
  # What a RowPane costs at 531, 1,000 and 5,000 rows, every row carrying all a
  # row can. The aim is 10 to 15 ms at any size; the limits here are loose, for
  # slow machines. `PERF=1` prints the numbers.
  use ExUnit.Case, async: false

  import ScenicWidgets.TestHelpers.RowPaneModels

  alias ScenicWidgets.RowPane.{Reducer, Renderer, State}
  alias Widgex.Frame

  @limit_ms 60

  defp rows(count) do
    for i <- 1..count do
      row("lib/some/directory/file_#{i}.ex", %{
        label: "file_#{i}.ex",
        depth: rem(i, 3),
        badge: %{text: "M", tone: :good},
        trailing: [%{text: "+#{i}", tone: :good}, %{text: "-3", tone: :bad}],
        marker: if(rem(i, 9) == 0, do: :dot),
        check: rem(i, 2) == 0,
        actions: [
          %{id: :add, glyph: "+", tooltip: "Add"},
          %{id: :drop, glyph: "x", tooltip: "Drop"}
        ]
      })
    end
  end

  defp median_ms(fun) do
    fun.()

    samples =
      for _ <- 1..21 do
        :erlang.garbage_collect()
        elem(:timer.tc(fun), 0)
      end

    Enum.at(Enum.sort(samples), 10) / 1000
  end

  test "a rebuild costs the same at any size" do
    for count <- [531, 1_000, 5_000] do
      rows = rows(count)

      state =
        State.new(%{
          id: :perf,
          frame: Frame.new(%{pin: {0, 0}, size: {300, 900}}),
          theme: %{row_height: 27, font_size: 15, tones: %{good: {1, 2, 3}, bad: {4, 5, 6}}},
          model: model(rows),
          focused: true
        })
        |> State.put_cursor(div(count, 2))

      graph = Renderer.render(state)
      changed = model(List.update_at(rows, 3, &%{&1 | check: true, label: "other"}))
      update = fn new -> Renderer.update(graph, state, new) end
      page = elem(Reducer.key(state, :key_pagedown), 0)
      down = elem(Reducer.key(%{state | cursor: state.cursor - 5}, :key_down), 0)

      costs = [
        {"full render", fn -> Renderer.render(state) end},
        {"new rows", fn -> update.(State.put_model(state, changed)) end},
        {"the same rows, busy",
         fn -> update.(State.put_model(state, model(rows, %{busy?: true}))) end},
        {"Page Down", fn -> update.(page) end},
        {"arrow key", fn -> update.(down) end},
        {"pointer to another row", fn -> update.(Reducer.hover(state, {100, 400})) end},
        {"wheel notch", fn -> update.(Reducer.wheel(state, -1, {100, 400})) end}
      ]

      for {label, fun} <- costs do
        ms = median_ms(fun)
        assert ms < @limit_ms, "#{label} at #{count} rows took #{ms} ms"

        if System.get_env("PERF"),
          do: IO.puts("PERF #{count} rows, #{label}: #{Float.round(ms, 2)} ms")
      end

      if System.get_env("PERF"),
        do: IO.puts("PERF #{count} rows, primitives: #{map_size(graph.primitives)}")

      assert map_size(graph.primitives) < 600
    end
  end
end
