defmodule ScenicWidgets.OverviewStripTest do
  use ExUnit.Case, async: false

  alias ScenicWidgets.OverviewStrip
  alias Widgex.Frame

  @source :overview_strip_test
  @pin {300, 50}

  defp mark(row, rows, kind, value), do: %{row: row, rows: rows, kind: kind, value: value}

  describe "where the marks are" do
    test "each is as far down the strip as its rows are in the document" do
      overview = %{
        rows: 100,
        marks: [mark(1, 10, :new, :a), Map.put(mark(51, 50, :old, :b), :narrow?, true)]
      }

      assert OverviewStrip.ticks(overview, 200, 20) ==
               [
                 %{top: 0.0, bottom: 20.0, kind: :new, value: :a, narrow?: false},
                 %{top: 100.0, bottom: 200.0, kind: :old, value: :b, narrow?: true}
               ]
    end

    test "a document shorter than the strip is not stretched: marks are beside their rows" do
      overview = %{rows: 10, marks: [mark(3, 2, :new, :a)]}

      assert OverviewStrip.ticks(overview, 400, 20) ==
               [%{top: 40.0, bottom: 80.0, kind: :new, value: :a, narrow?: false}]
    end

    test "one line of a long document can still be seen, at the end of it too" do
      overview = %{rows: 50_000, marks: [mark(1, 1, :new, 1), mark(50_000, 1, :old, 2)]}
      assert [first, last] = OverviewStrip.ticks(overview, 400, 20)
      assert first.top == 0.0 and first.bottom == 3.0
      assert last.top == 397.0 and last.bottom == 400.0
    end

    test "there are never more of them than there is room for" do
      marks = for n <- 1..20_000, do: mark(2 * n, 1, Enum.random([:new, :old]), n)
      ticks = OverviewStrip.ticks(%{rows: 40_001, marks: marks}, 600, 20)
      assert length(ticks) <= 600

      for [a, b] <- Enum.chunk_every(ticks, 2, 1, :discard), do: assert(b.top >= a.bottom)
      assert List.last(ticks).bottom <= 600
    end

    test "a point is nearest to one mark, and to none when there are none" do
      overview = %{rows: 100, marks: [mark(10, 1, :new, :a), mark(90, 1, :old, :b)]}
      ticks = OverviewStrip.ticks(overview, 100, 20)
      assert OverviewStrip.nearest(ticks, 0).value == :a
      assert OverviewStrip.nearest(ticks, 45).value == :a
      assert OverviewStrip.nearest(ticks, 55).value == :b
      assert OverviewStrip.nearest(ticks, 99).value == :b
      assert OverviewStrip.nearest([], 50) == nil
      assert OverviewStrip.ticks(nil, 100, 20) == []
      assert OverviewStrip.ticks(%{rows: 0, marks: []}, 100, 20) == []
    end
  end

  describe "in a scene" do
    defmodule Host do
      use Scenic.Scene

      def init(scene, {test, data}, _opts) do
        graph =
          Scenic.Graph.build()
          |> OverviewStrip.add_to_graph(data, id: :strip, translate: data.frame.pin.point)

        send(test, {:host, self(), scene.viewport})
        {:ok, scene |> assign(test: test) |> push_graph(graph)}
      end

      def handle_event(event, _from, scene) do
        send(scene.assigns.test, {:event, event})
        {:noreply, scene}
      end

      def handle_call({:put, value}, _from, scene),
        do: {:reply, put_child(scene, :strip, value), scene}

      def handle_call(:strip, _from, scene) do
        {:ok, [pid]} = child(scene, :strip)
        {:reply, pid, scene}
      end
    end

    setup do
      {:ok, _} = Application.ensure_all_started(:scenic)
      start_supervised!({Scenic.PubSub, []})
      Scenic.PubSub.register(@source)

      Scenic.PubSub.publish(@source, %{
        rows: 100,
        marks: [mark(10, 1, :new, 10), mark(90, 1, :old, 88)]
      })

      data = %{frame: frame(200), row_height: 20, source: @source, colors: colors({1, 2, 3})}
      name = :"overview_#{System.unique_integer([:positive])}"

      {:ok, _} =
        Scenic.ViewPort.start_link(
          name: name,
          size: {600, 400},
          theme: :dark,
          default_scene: {Host, {self(), data}},
          drivers: []
        )

      assert_receive {:host, host, viewport}, 2_000
      strip = eventually(fn -> strip(host) end)
      # On the screen: a click before that goes to nobody.
      point = {elem(@pin, 0) + 7, elem(@pin, 1) + 1}
      eventually(fn -> match?({:ok, ^strip, _}, Scenic.ViewPort.find_point(viewport, point)) end)
      {:ok, host: host, strip: strip, viewport: viewport}
    end

    defp frame(height), do: Frame.new(%{pin: @pin, size: {14, height}})

    defp colors(new),
      do: %{background: {0, 0, 0}, border: {9, 9, 9}, marks: %{new: new, old: {4, 5, 6}}}

    defp strip(host) do
      GenServer.call(host, :strip)
    catch
      :exit, _ -> nil
    end

    defp eventually(check, tries \\ 200) do
      cond do
        result = check.() -> result
        tries == 0 -> flunk("never became true")
        true -> Process.sleep(10) && eventually(check, tries - 1)
      end
    end

    defp assigns(strip), do: :sys.get_state(strip).assigns

    defp click(viewport, y, button \\ :btn_left) do
      {left, top} = @pin
      point = {left + 7, top + y}

      for action <- [1, 0],
          do:
            :ok =
              Scenic.ViewPort.Input.send(viewport, {:cursor_button, {button, action, [], point}})
    end

    defp fills(strip) do
      for {_uid, %{styles: %{fill: {:color, {:color_rgba, {r, g, b, _}}}}}} <-
            assigns(strip).graph.primitives,
          do: {r, g, b}
    end

    test "a click says what is at the nearest mark", %{viewport: viewport} do
      click(viewport, 40)
      assert_receive {:event, {:overview_clicked, :strip, 10}}, 1_000
      click(viewport, 199)
      assert_receive {:event, {:overview_clicked, :strip, 88}}, 1_000
      click(viewport, 199, :btn_right)
      refute_receive {:event, _}, 100
    end

    # Scenic tells whatever is under the pointer, wherever anything asks for it.
    test "the pointer passing over is none of its business", %{strip: strip} do
      over = {:cursor_pos, {7.0, 40.0}}
      Process.monitor(strip)
      send(strip, {:_input, over, over, :overview_strip})
      refute_receive {:DOWN, _, :process, ^strip, _}, 200
    end

    test "it follows its source, and with nothing to show there is nothing to click", context do
      %{strip: strip, viewport: viewport} = context
      Scenic.PubSub.publish(@source, %{rows: 10, marks: [mark(5, 1, :old, 5)]})
      eventually(fn -> {4, 5, 6} in fills(strip) and {1, 2, 3} not in fills(strip) end)
      Scenic.PubSub.publish(@source, nil)
      eventually(fn -> assigns(strip).ticks == [] end)
      click(viewport, 40)
      refute_receive {:event, _}, 100
    end

    test "marks that stay where they are are not drawn again", %{strip: strip} do
      graph = assigns(strip).graph
      marks = [mark(10, 1, :new, 10), mark(90, 1, :old, 89)]
      Scenic.PubSub.publish(@source, %{rows: 100, marks: marks})
      eventually(fn -> List.last(assigns(strip).ticks).value == 89 end)
      assert assigns(strip).graph == graph
    end

    test "it can be given another size and other colours", %{host: host, strip: strip} do
      :ok =
        GenServer.call(
          host,
          {:put, {:update, %{frame: frame(100), row_height: 20, colors: colors({7, 7, 7})}}}
        )

      eventually(fn -> {7, 7, 7} in fills(strip) end)
      assert List.last(assigns(strip).ticks).bottom <= 100
    end
  end
end
