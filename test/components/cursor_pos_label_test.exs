defmodule ScenicWidgets.CursorPosLabelTest do
  # The label as a running component in a driverless ViewPort: which document's
  # caret it names, and that it can be given another, or none.
  use ExUnit.Case, async: false

  alias ScenicWidgets.CursorPosLabel
  alias Widgex.Frame

  defmodule Host do
    use Scenic.Scene

    def init(scene, {test, data}, _opts) do
      graph = Scenic.Graph.build() |> CursorPosLabel.add_to_graph(data, id: :label)
      send(test, {:host, self()})
      {:ok, push_graph(scene, graph)}
    end

    def handle_call({:put, value}, _from, scene),
      do: {:reply, put_child(scene, :label, value), scene}

    def handle_call(:label, _from, scene) do
      {:ok, [pid]} = child(scene, :label)
      {:reply, pid, scene}
    end
  end

  setup_all do
    {:ok, _} = Application.ensure_all_started(:scenic)
    {:ok, _} = Application.ensure_all_started(:scenic_widget_contrib)
    start_supervised!({Scenic.PubSub, []})
    :ok
  end

  setup %{test: test} do
    # Named for the test: the last one's may not have been released yet.
    [one, two] = sources = [:"one, #{test}", :"two, #{test}"]
    for source <- sources, do: {:ok, _} = Scenic.PubSub.register(source)

    put(one, 3, 4)
    data = %{frame: Frame.new(%{pin: {0, 0}, size: {200, 30}}), source: one}

    {:ok, _viewport} =
      Scenic.ViewPort.start_link(
        name: :"label_#{System.unique_integer([:positive])}",
        size: {300, 200},
        theme: :dark,
        default_scene: {Host, {self(), data}},
        drivers: []
      )

    assert_receive {:host, host}, 2_000
    {:ok, host: host, one: one, two: two}
  end

  defp put(source, line, col),
    do: Scenic.PubSub.publish(source, %{cursor: %{line: line, col: col}})

  defp says(host) do
    graph = :sys.get_state(GenServer.call(host, :label)).assigns.graph
    [%{data: text}] = Scenic.Graph.get(graph, :cursor_pos_text)
    text
  end

  defp says?(host, text, tries \\ 100) do
    cond do
      says(host) == text -> true
      tries == 0 -> false
      true -> Process.sleep(10) && says?(host, text, tries - 1)
    end
  end

  test "it names the caret of the source it was given last, and of no other", %{
    host: host,
    one: one,
    two: two
  } do
    assert says?(host, "Ln 3, Col 4")

    put(two, 7, 8)
    GenServer.call(host, {:put, {:set_source, two}})
    assert says?(host, "Ln 7, Col 8")
    put(one, 1, 2)
    put(two, 9, 8)
    assert says?(host, "Ln 9, Col 8")
  end

  test "with no source it says nothing", %{host: host, one: one} do
    assert says?(host, "Ln 3, Col 4")
    GenServer.call(host, {:put, {:set_source, nil}})
    assert says?(host, "")
    put(one, 5, 5)
    refute says?(host, "Ln 5, Col 5", 5)
    GenServer.call(host, {:put, {:set_source, one}})
    assert says?(host, "Ln 5, Col 5")
  end
end
