defmodule ScenicWidgets.TextField.AnnotationsTest do
  # The column left of the line numbers that says something about runs of lines:
  # who wrote them, say.
  use ExUnit.Case, async: false

  alias ScenicWidgets.TextField
  alias ScenicWidgets.TextField.{Annotations, State}
  alias Widgex.Frame

  @notes %{
    a: %{text: "aaa Ann", tone: :text, tip: ["What Ann did", "", "at length"]},
    b: %{text: "bbb Bob", tone: :text, tip: []},
    new: %{text: "not saved", tone: :strong, tip: []}
  }

  defp payload(runs, count, extra \\ %{}),
    do:
      Map.merge(%{line_count: count, columns: 10, edited: :new, runs: runs, notes: @notes}, extra)

  defp lines(count), do: Enum.map(1..count, &"line #{&1}")
  defp keys(annotations, count), do: for(n <- 1..count, do: Annotations.at(annotations, n))

  describe "through an edit" do
    setup do
      {:ok, held: Annotations.new(payload([{1, 3, :a}, {4, 6, :b}], 6)), lines: lines(6)}
    end

    test "a line typed in is edited, and the rest stay as they were", %{held: held, lines: lines} do
      after_it = Annotations.shift_after_edit(held, lines, List.replace_at(lines, 1, "typed"))
      assert keys(after_it, 6) == [:a, :new, :a, :b, :b, :b]
      # And back to one run where it is not told apart.
      again = Annotations.shift_after_edit(%{after_it | edited: :a}, lines, tl(lines))
      assert again.line_count == 5
    end

    test "lines below one added or removed move with it", %{held: held, lines: lines} do
      more = Annotations.shift_after_edit(held, lines, List.insert_at(lines, 3, "x"))
      assert keys(more, 7) == [:a, :a, :a, :new, :b, :b, :b]
      fewer = Annotations.shift_after_edit(held, lines, List.delete_at(lines, 0))
      assert keys(fewer, 5) == [:a, :a, :b, :b, :b]
      assert fewer.line_count == 5
      none = Annotations.shift_after_edit(held, lines, [""])
      assert keys(none, 1) == [:new]
    end

    test "runs of one key that meet are one", %{held: held, lines: lines} do
      held = %{held | edited: :b}
      after_it = Annotations.shift_after_edit(held, lines, List.replace_at(lines, 2, "typed"))
      assert after_it.runs == [{1, 2, :a}, {3, 6, :b}]
    end
  end

  test "what is to be said is folded at spaces into the room there is" do
    assert Annotations.fold(["one two three", "", "four"], 8) == ["one two", "three", "", "four"]
    assert Annotations.fold(["exactly8"], 8) == ["exactly8"]
    # Where there is no space it is folded all the same, and no character is lost.
    assert Annotations.fold(["éééééééééé x"], 4) == ["éééé", "éééé", "éé x"]
  end

  test "a malformed payload crashes" do
    assert_raise FunctionClauseError, fn -> Annotations.new(Map.new(line_count: 1)) end
    assert Annotations.new(nil) == nil
  end

  # ── Live ──

  defmodule Host do
    use Scenic.Scene

    def init(scene, {test, data}, _opts) do
      graph = Scenic.Graph.build() |> TextField.add_to_graph(data, id: :field)
      send(test, {:host, self()})
      {:ok, scene |> assign(graph: graph, test: test) |> push_graph(graph)}
    end

    def handle_event(event, _from, scene) do
      send(scene.assigns.test, {:event, event})
      {:noreply, scene}
    end

    def handle_call(:field, _from, scene) do
      {:ok, [field]} = child(scene, :field)
      {:reply, field, scene}
    end
  end

  setup_all do
    {:ok, _} = Application.ensure_all_started(:scenic)
    {:ok, _} = Application.ensure_all_started(:scenic_widget_contrib)
    start_supervised!({Scenic.PubSub, []})
    :ok
  end

  defp start(extra \\ %{}) do
    data =
      Map.merge(
        %{
          id: :editor,
          frame: Frame.new(%{pin: {0, 0}, size: {600, 400}}),
          initial_text: Enum.join(lines(100), "\n"),
          wrap_mode: :none,
          show_line_numbers: true,
          font: %{
            name: :ibm_plex_mono,
            size: 20,
            path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
          }
        },
        extra
      )

    {:ok, _viewport} =
      Scenic.ViewPort.start_link(
        name: :"annotated_#{System.unique_integer([:positive])}",
        size: {600, 400},
        theme: :dark,
        default_scene: {Host, {self(), data}},
        drivers: []
      )

    assert_receive {:host, host}, 2_000
    GenServer.call(host, :field)
  end

  defp state(pid), do: :sys.get_state(pid).assigns.state
  defp put(pid, value), do: send(pid, {:_put_, value})
  defp input(pid, input), do: GenServer.cast(pid, {:user_input, input})

  # What the column says, by row.
  defp said(pid) do
    primitives = :sys.get_state(pid).assigns.graph.primitives

    for {_uid, %{id: {:annotation, row}, data: text}} <- primitives, into: %{}, do: {row, text}
  end

  defp tip(pid) do
    primitives = :sys.get_state(pid).assigns.graph.primitives
    for {_uid, %{id: {:annotation_tip, n}, data: text}} <- Enum.sort(primitives), do: {n, text}
  end

  defp events(acc \\ []) do
    receive do
      {:event, event} -> events([event | acc])
    after
      20 -> Enum.reverse(acc)
    end
  end

  test "the column is there while there is something in it, and moves the text over" do
    pid = start()
    before = state(pid).line_number_width
    assert said(pid) == %{}
    put(pid, {:set_annotations, payload([{1, 3, :a}, {4, 100, :b}], 100)})
    now = state(pid)
    assert now.line_number_width == before + State.annotation_width(now)
    assert now.scroll.viewport_width == 600 - now.line_number_width
    # Said once for a run, and again in a long one.
    assert %{1 => "aaa Ann", 4 => "bbb Bob", 24 => "bbb Bob"} = said = said(pid)
    refute Map.has_key?(said, 2)
    refute Map.has_key?(said, 5)

    put(pid, {:set_annotations, nil})
    assert state(pid).line_number_width == before
    assert said(pid) == %{}
  end

  test "there is none without line numbers" do
    pid = start(%{show_line_numbers: false})
    put(pid, {:set_annotations, payload([{1, 100, :a}], 100)})
    assert State.annotation_width(state(pid)) == 0
    assert said(pid) == %{}
  end

  test "it follows what is typed, and one for another text waits" do
    pid = start()
    put(pid, {:set_annotations, payload([{1, 100, :a}], 100)})
    put(pid, :focus)
    input(pid, {:key, {:key_down, 1, []}})
    input(pid, {:codepoint, {"x", []}})
    assert %{1 => "aaa Ann", 2 => "not saved", 3 => "aaa Ann"} = said(pid)
    input(pid, {:key, {:key_enter, 1, []}})
    assert %{1 => "aaa Ann", 2 => "not saved", 4 => "aaa Ann"} = said(pid)
    assert state(pid).annotations.line_count == 101

    put(pid, {:set_annotations, payload([{1, 102, :b}], 102)})
    assert said(pid)[1] == "aaa Ann"
    input(pid, {:key, {:key_enter, 1, []}})
    assert said(pid)[1] == "bbb Bob"
  end

  test "a click in the column is the host's, and nothing else" do
    pid = start(%{folding: true, focused: false})
    put(pid, {:set_annotations, payload([{1, 3, :a}, {4, 100, :b}], 100)})
    cursor = state(pid).cursor
    input(pid, {:cursor_button, {:btn_left, 1, [], {20, 4 * 20 + 10}}})
    state(pid)
    assert events() == [{:annotation_clicked, :editor, 5}]
    assert state(pid).cursor == cursor
    refute state(pid).focused
    # Below the text there is nothing to click; beside it the gutter is itself.
    width = State.annotation_width(state(pid))
    input(pid, {:cursor_button, {:btn_left, 1, [], {width + 5, 30}}})
    state(pid)
    refute Enum.any?(events(), &match?({:annotation_clicked, _, _}, &1))
  end

  test "resting on it says more, and moving away or typing takes that back" do
    pid = start()
    put(pid, {:set_annotations, payload([{1, 3, :a}, {4, 100, :b}], 100)})
    input(pid, {:cursor_pos, {20, 30}})
    assert state(pid).annotation_hover == :a
    assert tip(pid) == []
    Process.sleep(500)
    assert tip(pid) == [{1, "What Ann did"}, {2, ""}, {3, "at length"}]
    # It reads on while the pointer stays with the same run.
    input(pid, {:cursor_pos, {25, 50}})
    assert length(tip(pid)) == 3
    input(pid, {:cursor_pos, {400, 50}})
    assert tip(pid) == []
    assert state(pid).annotation_hover == nil

    # One with nothing to say says nothing.
    input(pid, {:cursor_pos, {20, 90}})
    Process.sleep(500)
    assert tip(pid) == []
    input(pid, {:cursor_pos, {20, 30}})
    Process.sleep(500)
    assert length(tip(pid)) == 3
    # It is over by the time the text moves.
    input(pid, {:cursor_scroll, {{0, -3}, {100, 100}}})
    assert tip(pid) == []
  end
end
