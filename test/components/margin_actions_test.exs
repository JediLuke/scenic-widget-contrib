defmodule ScenicWidgets.MarginActionsTest do
  use ExUnit.Case, async: false

  alias ScenicWidgets.MarginActions
  alias Widgex.Frame

  @source :margin_actions_test
  @pin {300, 50}
  @actions [%{id: :stage, label: "+"}, %{id: :discard, label: "x"}]

  defp mark(row, rows, kind, value), do: %{row: row, rows: rows, kind: kind, value: value}

  describe "where the buttons are" do
    defp placed(marks, offset, height \\ 100),
      do:
        MarginActions.placed(
          %{rows: 1000, marks: marks},
          height,
          20,
          offset,
          @actions
        )

    test "at the first row of what they are for, as far as the document is scrolled" do
      assert [%{top: 40, bottom: 80, at: 40, value: :a}] = placed([mark(3, 2, :new, :a)], 0)
      assert [%{top: 30, bottom: 70, at: 30}] = placed([mark(3, 2, :new, :a)], 10)
    end

    test "they stay in sight while any of it is, and no lower than its last row" do
      assert [%{top: -60, bottom: 140, at: 0}] = placed([mark(1, 10, :new, :a)], 60)
      assert [%{top: -190, bottom: 10, at: -10}] = placed([mark(1, 10, :new, :a)], 190)
      assert placed([mark(1, 10, :new, :a)], 200) == []
      assert placed([mark(6, 1, :new, :a)], 0) == []
    end

    test "each has those of the buttons it names, in its own order, or all" do
      marks = [
        mark(1, 1, :new, 1),
        Map.merge(mark(2, 1, :new, 1), %{key: :b, actions: [:discard]})
      ]

      assert [all, some] = placed(marks, 0)
      assert {all.key, all.actions} == {1, @actions}
      assert {some.key, some.actions} == {:b, [%{id: :discard, label: "x"}]}
    end

    test "with nothing there are none" do
      assert MarginActions.placed(nil, 100, 20, 0, @actions) == []
    end
  end

  describe "in a scene" do
    defmodule Host do
      use Scenic.Scene

      def init(scene, {test, data}, _opts) do
        graph =
          Scenic.Graph.build()
          |> MarginActions.add_to_graph(data, id: :margin, translate: data.frame.pin.point)

        send(test, {:host, self(), scene.viewport})
        {:ok, scene |> assign(test: test) |> push_graph(graph)}
      end

      def handle_event(event, _from, scene) do
        send(scene.assigns.test, {:event, event})
        {:noreply, scene}
      end

      def handle_call({:put, value}, _from, scene),
        do: {:reply, put_child(scene, :margin, value), scene}

      def handle_call(:margin, _from, scene) do
        {:ok, [pid]} = child(scene, :margin)
        {:reply, pid, scene}
      end
    end

    setup do
      {:ok, _} = Application.ensure_all_started(:scenic)
      start_supervised!({Scenic.PubSub, []})
      Scenic.PubSub.register(@source)
      publish([mark(2, 3, :new, 10), mark(50, 1, :new, 88)])

      name = :"margin_#{System.unique_integer([:positive])}"

      {:ok, _} =
        Scenic.ViewPort.start_link(
          name: name,
          size: {600, 400},
          theme: :dark,
          default_scene: {Host, {self(), Map.put(changes(), :source, @source)}},
          drivers: []
        )

      assert_receive {:host, host, viewport}, 2_000
      margin = eventually(fn -> margin(host) end)
      point = {elem(@pin, 0) + 7, elem(@pin, 1) + 1}
      eventually(fn -> match?({:ok, ^margin, _}, Scenic.ViewPort.find_point(viewport, point)) end)
      {:ok, host: host, margin: margin, viewport: viewport}
    end

    defp publish(marks), do: Scenic.PubSub.publish(@source, %{rows: 100, marks: marks})

    defp changes(actions \\ @actions) do
      %{
        frame: Frame.new(%{pin: @pin, size: {40, 200}}),
        row_height: 20,
        top: 4,
        font: :roboto,
        actions: actions,
        colors: %{
          background: {0, 0, 0},
          border: {9, 9, 9},
          button: {8, 8, 8},
          hover: {7, 7, 7},
          text: {6, 6, 6},
          marks: %{new: {1, 2, 3}}
        }
      }
    end

    defp margin(host) do
      GenServer.call(host, :margin)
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

    defp assigns(margin), do: :sys.get_state(margin).assigns

    defp input(viewport, x, y, event) do
      {left, top} = @pin
      :ok = Scenic.ViewPort.Input.send(viewport, event.({left + x, top + y}))
    end

    defp click(viewport, x, y) do
      for down <- [1, 0],
          do: input(viewport, x, y, &{:cursor_button, {:btn_left, down, [], &1}})
    end

    test "each button says what it is for", %{viewport: viewport} do
      click(viewport, 10, 30)
      assert_receive {:event, {:margin_action, :margin, :stage, 10}}, 1_000
      click(viewport, 30, 30)
      assert_receive {:event, {:margin_action, :margin, :discard, 10}}, 1_000
      # Beside the change, but not on a button; and beside no change.
      click(viewport, 10, 70)
      click(viewport, 10, 130)
      refute_receive {:event, _}, 100
    end

    test "the space above the first row is not of any row", %{viewport: viewport} do
      publish([mark(1, 1, :new, 1)])
      click(viewport, 10, 2)
      refute_receive {:event, _}, 100
      click(viewport, 10, 22)
      assert_receive {:event, {:margin_action, :margin, :stage, 1}}, 1_000
    end

    test "it goes where the document is scrolled to", %{host: host, viewport: viewport} do
      :ok = GenServer.call(host, {:put, {:scroll_to, %{offset_x: 0, offset_y: 900}}})
      click(viewport, 10, 90)
      assert_receive {:event, {:margin_action, :margin, :stage, 88}}, 1_000
    end

    test "it follows its source", %{margin: margin, viewport: viewport} do
      publish([mark(5, 1, :new, 5)])
      eventually(fn -> match?([%{value: 5}], assigns(margin).placed) end)
      click(viewport, 10, 90)
      assert_receive {:event, {:margin_action, :margin, :stage, 5}}, 1_000
      Scenic.PubSub.publish(@source, nil)
      eventually(fn -> assigns(margin).placed == [] end)
    end

    test "the button under the pointer is lit, until it leaves", context do
      %{margin: margin, viewport: viewport} = context
      input(viewport, 30, 30, &{:cursor_pos, &1})
      eventually(fn -> assigns(margin).hovered == {:discard, 10} end)
      # As the viewport says it to whatever the pointer was on.
      leave = {:cursor_leave, {-100, 30}}
      send(margin, {:_input, leave, leave, :margin_actions})
      eventually(fn -> assigns(margin).hovered == nil end)
    end

    test "a mark with fewer buttons has them from the left, and goes by its key", context do
      %{host: host, margin: margin, viewport: viewport} = context
      actions = [%{id: :undo, label: "-"} | @actions]
      :ok = GenServer.call(host, {:put, {:update, Map.put(changes(actions), :columns, 2)}})
      eventually(fn -> assigns(margin).columns == 2 end)

      publish([
        Map.merge(mark(2, 1, :new, 10), %{key: :first, actions: [:undo]}),
        Map.merge(mark(3, 1, :new, 10), %{key: :second, actions: [:stage, :discard]})
      ])

      eventually(fn -> match?([%{key: :first}, _], assigns(margin).placed) end)
      click(viewport, 30, 30)
      refute_receive {:event, _}, 100
      click(viewport, 10, 30)
      assert_receive {:event, {:margin_action, :margin, :undo, :first}}, 1_000
      click(viewport, 30, 50)
      assert_receive {:event, {:margin_action, :margin, :discard, :second}}, 1_000
      assert is_map_key(assigns(margin).graph.ids, {:margin_action, :undo, :first})
    end

    test "it can be given other buttons, and they have names", context do
      %{host: host, margin: margin, viewport: viewport} = context
      :ok = GenServer.call(host, {:put, {:update, changes([%{id: :unstage, label: "-"}])}})
      eventually(fn -> length(assigns(margin).actions) == 1 end)

      assert is_map_key(assigns(margin).graph.ids, {:margin_action, :unstage, 10})

      click(viewport, 30, 30)
      assert_receive {:event, {:margin_action, :margin, :unstage, 10}}, 1_000
    end
  end
end
