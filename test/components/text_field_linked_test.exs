defmodule ScenicWidgets.TextFieldLinkedTest do
  # Two live TextFields side by side in a driverless ViewPort, the parent
  # passing each one's scroll to the other as a host does: decorations from a
  # source, linked scrolling, and what a field tells its parent.
  use ExUnit.Case, async: false

  alias ScenicWidgets.TextField
  alias ScenicWidgets.TextField.{Renderer, State}
  alias Widgex.Frame

  @line_count 300

  defmodule Pair do
    use Scenic.Scene

    def init(scene, {test, left, right}, _opts) do
      graph =
        Scenic.Graph.build()
        |> TextField.add_to_graph(left, id: :left)
        |> TextField.add_to_graph(right, id: :right, translate: {600, 0})

      send(test, {:pair, self()})
      {:ok, scene |> assign(graph: graph, test: test) |> push_graph(graph)}
    end

    def handle_event({:scrolled, id, offsets} = event, _from, scene) do
      send(scene.assigns.test, {:parent, event})
      :ok = put_child(scene, if(id == :left, do: :right, else: :left), {:scroll_to, offsets})
      {:noreply, scene}
    end

    def handle_event(event, _from, scene) do
      send(scene.assigns.test, {:parent, event})
      {:noreply, scene}
    end

    def handle_call(:children, _from, scene) do
      {:ok, [left]} = child(scene, :left)
      {:ok, [right]} = child(scene, :right)
      {:reply, {left, right}, scene}
    end
  end

  # A store: owns a source and publishes what it is told to. It echoes the
  # actions dispatched to it.
  defmodule Store do
    use GenServer

    def start_link(sources), do: GenServer.start_link(__MODULE__, {self(), sources})
    def publish(pid, source, data), do: GenServer.call(pid, {:publish, source, data})

    def init({test, sources}) do
      for source <- sources, do: {:ok, _} = Scenic.PubSub.register(source, [])
      {:ok, test}
    end

    def handle_call({:publish, source, data}, _from, test),
      do: {:reply, Scenic.PubSub.publish(source, data), test}

    def handle_cast(message, test) do
      send(test, {:store, message})
      {:noreply, test}
    end
  end

  setup_all do
    {:ok, _} = Application.ensure_all_started(:scenic)
    {:ok, _} = Application.ensure_all_started(:scenic_widget_contrib)
    start_supervised!({Scenic.PubSub, []})
    :ok
  end

  defp text(count \\ @line_count, width \\ 1),
    do: Enum.map_join(1..count, "\n", &String.duplicate("line #{&1} of the text. ", width))

  defp field(id, extra) do
    Map.merge(
      %{
        id: id,
        frame: Frame.new(%{pin: {0, 0}, size: {600, 400}}),
        initial_text: text(),
        wrap_mode: :none,
        show_line_numbers: true,
        scroll_link: true,
        font: %{
          name: :ibm_plex_mono,
          size: 20,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      },
      extra
    )
  end

  defp decorations(parts, line_count \\ @line_count),
    do:
      Map.merge(
        %{line_count: line_count, fill: %{}, line_bg: %{}, ranges: %{}, marks: %{}},
        parts
      )

  defp start_pair(left_extra \\ %{}, right_extra \\ %{}) do
    {:ok, _viewport} =
      Scenic.ViewPort.start_link(
        name: :"linked_#{System.unique_integer([:positive])}",
        size: {1200, 400},
        theme: :dark,
        default_scene: {Pair, {self(), field(:left, left_extra), field(:right, right_extra)}},
        drivers: []
      )

    assert_receive {:pair, pair}, 2_000
    {left, right} = GenServer.call(pair, :children)
    %{pair: pair, left: left, right: right}
  end

  defp state(pid), do: :sys.get_state(pid).assigns.state
  defp graph(pid), do: :sys.get_state(pid).assigns.graph
  defp put(pid, value), do: send(pid, {:_put_, value})
  defp input(pid, input), do: GenServer.cast(pid, {:user_input, input})
  defp wheel(pid, dx, dy), do: input(pid, {:cursor_scroll, {{dx, dy}, {100, 100}}})
  defp key(pid, key, mods \\ []), do: input(pid, {:key, {key, 1, mods}})

  defp offsets(pid) do
    scroll = state(pid).scroll
    {scroll.offset_x, scroll.offset_y}
  end

  # Everything the driver sent has been handled by the parent and the peer.
  defp settle(%{pair: pair, left: left, right: right}) do
    for pid <- [left, right, pair, left, right, pair], do: :sys.get_state(pid)
    :ok
  end

  defp events(acc \\ []) do
    receive do
      {:parent, event} -> events([event | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  describe "decoration_source" do
    test "what was published before the field existed is in its first frame" do
      source = :"deco_#{System.unique_integer([:positive])}"
      {:ok, store} = Store.start_link([source])
      :ok = Store.publish(store, source, decorations(%{fill: %{2 => 3}, marks: %{2 => "+"}}))
      _ = :sys.get_state(Scenic.PubSub)

      pair = start_pair(%{decoration_source: source, first_visible_line: 100})
      assert state(pair.left).decorations.fill == %{2 => 3}
      assert Renderer.display_row_count(state(pair.left)) == @line_count + 3
      # Line 100 at the top, the filler above it counted.
      assert offsets(pair.left) == {0, (99 + 3) * 20}

      # The field without a source knows nothing of it.
      assert state(pair.right).decorations == nil
    end

    test "publishes are shown, nil takes them away, and one for other text is refused" do
      source = :"deco_#{System.unique_integer([:positive])}"
      {:ok, store} = Store.start_link([source])
      pair = start_pair(%{decoration_source: source})
      plain_width = state(pair.left).line_number_width

      publish = fn payload ->
        :ok = Store.publish(store, source, payload)
        :sys.get_state(Scenic.PubSub)
        state(pair.left)
      end

      shown = publish.(decorations(%{fill: %{2 => 3}, line_bg: %{3 => :a}, marks: %{3 => "+"}}))
      assert shown.decorations.fill == %{2 => 3}
      assert shown.line_number_width == plain_width + State.mark_column_width(shown)
      assert [_] = Scenic.Graph.get(graph(pair.left), {:decoration_filler, 2})
      assert [_] = Scenic.Graph.get(graph(pair.left), {:decoration_mark, 3})

      assert publish.(decorations(%{fill: %{9 => 9}}, @line_count + 1)).decorations ==
               shown.decorations

      gone = publish.(nil)
      assert gone.decorations == nil
      assert gone.line_number_width == plain_width
      assert Scenic.Graph.get(graph(pair.left), {:decoration_filler, 2}) == []
    end

    test "store-backed: held through an edit, and taken up when they outran the text" do
      [text_source, deco_source] =
        for name <- ["text", "deco"], do: :"#{name}_#{System.unique_integer([:positive])}"

      {:ok, store} = Store.start_link([text_source, deco_source])
      lines = Enum.map(1..50, &"line #{&1}")

      show = fn uuid, lines ->
        snapshot = %{uuid: uuid, data: lines, cursor: %{line: 1, col: 1}, selection: nil}
        :ok = Store.publish(store, text_source, snapshot)
      end

      decorate = fn payload -> :ok = Store.publish(store, deco_source, payload) end
      show.("a", lines)
      :sys.get_state(Scenic.PubSub)

      pair =
        start_pair(%{
          input_mode: :store_backed,
          source: text_source,
          dispatch: store,
          decoration_source: deco_source
        })

      now = fn ->
        :sys.get_state(Scenic.PubSub)
        state(pair.left)
      end

      decorate.(decorations(%{fill: %{10 => 2}, marks: %{10 => "+"}}, 50))
      assert now.().decorations.fill == %{10 => 2}
      height = now.().scroll.content_height

      # A line added above: the decorations go with their line at once.
      show.("a", ["new" | lines])
      assert now.().decorations.fill == %{11 => 2}
      assert now.().decorations.marks == %{11 => "+"}
      assert now.().scroll.content_height == height + 20

      # Computed for text this field has not been shown yet: kept waiting.
      decorate.(decorations(%{fill: %{20 => 4}}, 52))
      assert now.().decorations.fill == %{11 => 2}
      show.("a", ["newer", "new" | lines])
      assert now.().decorations.fill == %{20 => 4}

      # A paste of more than 200 lines drops them.
      show.("a", Enum.map(1..300, &"pasted #{&1}") ++ lines)
      assert now.().decorations == nil

      # The next document's decorations may arrive before it does; its id
      # keeps them off this one even with the same number of lines.
      decorate.(decorations(%{fill: %{1 => 1}}, 350) |> Map.put(:buffer_id, "a"))
      assert now.().decorations.fill == %{1 => 1}
      decorate.(decorations(%{fill: %{5 => 5}}, 350) |> Map.put(:buffer_id, "b"))
      assert now.().decorations.fill == %{1 => 1}
      show.("b", Enum.map(1..350, &"other #{&1}"))
      assert now.().decorations.fill == %{5 => 5}

      # And a document nobody decorated starts with none.
      show.("c", Enum.map(1..350, &"third #{&1}"))
      assert now.().decorations == nil
    end
  end

  describe "set_decorations" do
    test "does what the source does; typing moves them, in a field with no store" do
      pair = start_pair()
      put(pair.left, {:set_decorations, decorations(%{fill: %{5 => 2}, marks: %{5 => "+"}})})
      put(pair.left, :focus)
      # Fields ignore keys in the instant after they are focused.
      Process.sleep(100)
      key(pair.left, :key_enter)

      left = state(pair.left)
      assert length(left.lines) == @line_count + 1
      assert left.decorations.fill == %{6 => 2}
      assert left.scroll.content_height == (@line_count + 1 + 2) * 20 + 10
      assert [%{data: "+"}] = Scenic.Graph.get(graph(pair.left), {:decoration_mark, 6})

      put(pair.left, {:set_decorations, nil})
      assert state(pair.left).decorations == nil
    end

    test "the caret in use stays at its height when filler comes and goes above it" do
      pair = start_pair(%{initial_cursor: {50, 1}})
      put(pair.left, :focus)
      put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 900}})

      caret_y = fn ->
        left = state(pair.left)
        {row, _} = Renderer.source_to_display_cursor(left, left.cursor)
        (row - 1) * 20 - left.scroll.offset_y
      end

      before = caret_y.()
      put(pair.left, {:set_decorations, decorations(%{fill: %{10 => 7, 60 => 5}})})
      assert caret_y.() == before
      assert offsets(pair.left) == {0, 900 + 7 * 20}
      put(pair.left, {:set_decorations, nil})
      assert offsets(pair.left) == {0, 900}
    end

    test "with no caret in use and no link, the line at the top stays there" do
      pair = start_pair(%{scroll_link: false})
      put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 905}})
      put(pair.left, {:set_decorations, decorations(%{fill: %{10 => 7}})})
      assert offsets(pair.left) == {0, 905 + 7 * 20}
    end
  end

  describe "collapsed lines" do
    # Lines 11 to 60 are one row, the eleventh.
    defp collapsed(extra \\ %{}),
      do: decorations(Map.put(extra, :collapsed, %{11 => %{count: 50, label: "… 50 lines"}}))

    defp click(%{left: left} = pair, point) do
      input(left, {:cursor_button, {:btn_left, 1, [], point}})
      input(left, {:cursor_button, {:btn_left, 0, [], point}})
      settle(pair)
    end

    test "a click on the row is the host's, wherever on it, and moves nothing" do
      pair = start_pair()
      put(pair.left, {:set_decorations, collapsed()})
      before = state(pair.left).cursor

      for x <- [5, 200, 500] do
        click(pair, {x, 10 * 20 + 14})
        assert events() == [{:collapsed_clicked, :left, 11}]
      end

      assert state(pair.left).cursor == before
      # The row below it is a line like any other, and so is the scrollbar.
      click(pair, {200, 11 * 20 + 14})
      assert {61, _col} = state(pair.left).cursor
      refute Enum.any?(events(), &match?({:collapsed_clicked, _, _}, &1))
      click(pair, {593, 10 * 20 + 14})
      assert [{:scrolled, :left, _paged}] = events()
      put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 0}})
      # Under a menu it is not there to be clicked.
      put(pair.left, {:set_overlay_open, true})
      click(pair, {200, 10 * 20 + 14})
      refute Enum.any?(events(), &match?({:collapsed_clicked, _, _}, &1))
    end

    test "a caret that comes to a line inside is reported, and one that passes is not" do
      pair = start_pair(%{initial_cursor: {10, 1}})
      put(pair.left, {:set_decorations, collapsed()})
      put(pair.left, :focus)
      Process.sleep(100)
      key(pair.left, :key_down)
      settle(pair)
      assert state(pair.left).cursor == {61, 1}
      refute Enum.any?(events(), &match?({:hidden_line_reached, _, _}, &1))
      key(pair.left, :key_left)
      settle(pair)
      assert {60, _col} = state(pair.left).cursor
      assert {:hidden_line_reached, :left, 60} in events()
    end

    test "the caret stays at its height when lines above it are collapsed and shown" do
      pair = start_pair(%{initial_cursor: {100, 1}})
      put(pair.left, :focus)
      put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 1900}})
      put(pair.left, {:set_decorations, collapsed()})
      assert offsets(pair.left) == {0, 1900 - 49 * 20}
      put(pair.left, {:set_decorations, decorations(%{})})
      assert offsets(pair.left) == {0, 1900}
    end
  end

  describe "linked scrolling" do
    test "driving either field in turn moves both, once each, with no echo" do
      pair = start_pair()

      for i <- 1..60 do
        {driver, follower, id} =
          if rem(i, 2) == 0,
            do: {pair.left, pair.right, :left},
            else: {pair.right, pair.left, :right}

        wheel(driver, 0, -2)
        settle(pair)
        {0, y} = offsets(driver)
        assert y > 0
        assert offsets(follower) == {0, y}
        assert events() == [{:scrolled, id, %{offset_x: 0, offset_y: y}}]
      end
    end

    test "scroll_to moves the view, clamps, and reports nothing" do
      pair = start_pair()
      put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 777}})
      settle(pair)
      assert offsets(pair.left) == {0, 777}
      put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 1_000_000}})
      settle(pair)
      left = state(pair.left)
      assert left.scroll.offset_y == left.scroll.content_height - left.scroll.viewport_height
      assert offsets(pair.right) == {0, 0}
      assert events() == []
    end

    test "following the caret and dragging the scrollbar are scrolls the user caused" do
      pair = start_pair()
      put(pair.left, :focus)
      Process.sleep(100)
      for _ <- 1..40, do: key(pair.left, :key_down)
      settle(pair)
      {0, y} = offsets(pair.left)
      assert y > 0
      assert offsets(pair.right) == {0, y}
      assert {:scrolled, :left, %{offset_x: 0, offset_y: y}} in events()

      {track_start, _length, _content, _viewport} =
        State.scrollbar_track_info(state(pair.right), :y)

      thumb_y = track_start + div(trunc(y * 400), 300 * 20) + 5
      input(pair.right, {:cursor_button, {:btn_left, 1, [], {593, thumb_y}}})
      input(pair.right, {:cursor_pos, {593, thumb_y + 100}})
      input(pair.right, {:cursor_button, {:btn_left, 0, [], {593, thumb_y + 100}}})
      settle(pair)
      {0, dragged} = offsets(pair.right)
      assert dragged > y
      assert offsets(pair.left) == {0, dragged}
      assert [{:scrolled, :right, %{offset_y: ^dragged}} | _] = Enum.reverse(events())
    end

    test "a field too narrow to follow sideways does not pull its peer back" do
      pair = start_pair(%{}, %{initial_text: text(@line_count, 6)})
      wheel(pair.right, -5, 0)
      settle(pair)
      {x, 0} = offsets(pair.right)
      assert x > 0
      assert offsets(pair.left) == {0, 0}

      wheel(pair.left, 0, -2)
      settle(pair)
      {0, y} = offsets(pair.left)
      assert offsets(pair.right) == {x, y}
    end

    test "a field with no room yet takes its place when filler makes some" do
      pair = start_pair(%{initial_text: text(100)}, %{initial_text: text(120)})
      put(pair.right, {:action, {:move_cursor, :text_end}})
      wheel(pair.right, 0, -200)
      settle(pair)
      {0, y} = offsets(pair.right)
      assert offsets(pair.left) == {0, y - 20 * 20}

      put(pair.left, {:set_decorations, decorations(%{fill: %{101 => 20}}, 100)})
      settle(pair)
      assert offsets(pair.left) == {0, y}
      assert offsets(pair.right) == {0, y}
    end

    test "a field that was not asked to link says nothing; it can be asked later" do
      pair = start_pair(%{scroll_link: false})
      wheel(pair.left, 0, -2)
      settle(pair)
      assert events() == []
      put(pair.left, {:update_settings, %{scroll_link: true}})
      wheel(pair.left, 0, -2)
      settle(pair)
      assert [{:scrolled, :left, _offsets}] = events()
    end

    test "wrap turned off in place lets the wheel scroll sideways" do
      pair = start_pair(%{wrap_mode: :word, initial_text: text(@line_count, 6)})
      put(pair.left, {:update_settings, %{wrap_mode: :none}})
      wheel(pair.left, -5, 0)
      assert {x, 0} = offsets(pair.left)
      assert x > 0
    end
  end

  test "decorations that arrive while the top is in view show the filler above line 1" do
    pair = start_pair(%{scroll_link: false})
    put(pair.left, {:set_decorations, decorations(%{fill: %{1 => 3}})})
    assert offsets(pair.left) == {0, 0}
    assert Renderer.row_kind(state(pair.left), 1) == :filler

    # Further down, it is the text in view that stays.
    put(pair.left, {:set_decorations, nil})
    wheel(pair.left, 0, -5)
    {_x, before} = offsets(pair.left)
    assert before > 0
    put(pair.left, {:set_decorations, decorations(%{fill: %{1 => 3}})})
    assert offsets(pair.left) == {0, before + 3 * State.line_height(state(pair.left))}
  end

  # A store-backed field and what it needs, showing `lines` as document "a".
  defp stored_field(lines, extra \\ %{}) do
    [text_source, deco_source] =
      for name <- ["text", "deco"], do: :"#{name}_#{System.unique_integer([:positive])}"

    {:ok, store} = Store.start_link([text_source, deco_source])

    show = fn uuid, lines, more ->
      snapshot = %{uuid: uuid, data: lines, cursor: %{line: 1, col: 1}, selection: nil}
      :ok = Store.publish(store, text_source, Map.merge(snapshot, more))
      :sys.get_state(Scenic.PubSub)
    end

    show.("a", lines, %{})

    pair =
      start_pair(
        Map.merge(
          %{
            input_mode: :store_backed,
            source: text_source,
            dispatch: store,
            decoration_source: deco_source,
            initial_text: Enum.join(lines, "\n"),
            buffer_id: "a"
          },
          extra
        )
      )

    # Started, or it would begin with what is published next.
    settle(pair)

    decorate = fn payload ->
      :ok = Store.publish(store, deco_source, payload)
      :sys.get_state(Scenic.PubSub)
    end

    Map.merge(pair, %{show: show, decorate: decorate, store: store})
  end

  defp code(count), do: Enum.flat_map(1..count, &["head #{&1}", "  body", "  body"])

  describe "folding turned off" do
    test "opens the folds, refuses new ones, and gives them back" do
      pair = start_pair(%{initial_text: Enum.join(code(40), "\n"), folds: [4, 10]})
      assert Renderer.display_row_count(state(pair.left)) == 120 - 2

      put(pair.left, {:update_settings, %{folding: false}})
      assert Renderer.display_row_count(state(pair.left)) == 120
      put(pair.left, {:action, {:toggle_fold, 1}})
      put(pair.left, {:action, {:fold_to_level, 1}})
      input(pair.left, {:cursor_button, {:btn_left, 1, [], {10, 5}}})
      input(pair.left, {:cursor_button, {:btn_right, 1, [], {10, 5}}})
      assert state(pair.left).folds == MapSet.new()
      assert state(pair.left).gutter_menu == nil

      # Said again, as hosts do, it is no different.
      put(pair.left, {:update_settings, %{folding: false}})
      put(pair.left, {:update_settings, %{folding: true}})
      assert state(pair.left).folds == MapSet.new([4, 10])
      put(pair.left, {:update_settings, %{folding: true}})
      assert state(pair.left).folds == MapSet.new([4, 10])
    end

    test "the folds given back followed the edits, and opened for the caret" do
      field = stored_field(code(40))
      put(field.left, {:action, {:toggle_fold, 4}})
      put(field.left, {:action, {:toggle_fold, 10}})
      put(field.left, {:update_settings, %{folding: false}})

      field.show.("a", ["new" | code(40)], %{cursor: %{line: 6, col: 1}})
      assert state(field.left).folds == MapSet.new()
      put(field.left, {:update_settings, %{folding: true}})
      assert state(field.left).folds == MapSet.new([11])
    end

    test "a view stored meanwhile still has the folds, and another document's are its own" do
      field = stored_field(code(40))
      put(field.left, {:action, {:toggle_fold, 4}})
      put(field.left, {:update_settings, %{folding: false}})
      :sys.get_state(field.left)
      wheel(field.left, 0, -2)
      :sys.get_state(field.left)
      :sys.get_state(field.store)
      assert %{folds: [4], offset_y: y} = List.last(views())
      assert y > 0

      field.show.("b", code(30), %{pane_view: %{offset_x: 0, offset_y: 0, folds: [7]}})
      assert state(field.left).folds == MapSet.new()
      put(field.left, {:update_settings, %{folding: true}})
      assert state(field.left).folds == MapSet.new([7])
    end

    test "a field can start with it off" do
      pair =
        start_pair(%{initial_text: Enum.join(code(4), "\n"), folds: [4], folding: false})

      assert state(pair.left).folds == MapSet.new()
      put(pair.left, {:update_settings, %{folding: true}})
      assert state(pair.left).folds == MapSet.new([4])
    end
  end

  defp views(acc \\ []) do
    receive do
      {:store, {:view_state, view}} -> views([view | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  describe "the view that is stored, and restored" do
    test "is counted without filler, so it means the same with and without it" do
      lines = Enum.map(1..300, &"line #{&1}")
      field = stored_field(lines, %{focused: true})
      filler = Map.put(decorations(%{fill: %{10 => 7, 40 => 5}}), :buffer_id, "a")
      field.decorate.(filler)
      wheel(field.left, 0, -10)
      :sys.get_state(field.left)
      :sys.get_state(field.store)
      {0, y} = offsets(field.left)
      top = trunc(y / 20) + 1
      {line, _} = Renderer.display_to_source_cursor(state(field.left), {top, 1})
      view = List.last(views())
      assert trunc(view.offset_y / 20) + 1 == line

      # Away and back, with the caret in sight: the same place, every time.
      cursor = %{line: line + 3, col: 1}

      for _round <- 1..3 do
        field.decorate.(nil)
        field.show.("b", lines, %{pane_view: %{offset_x: 0, offset_y: 0, folds: []}})
        field.show.("a", lines, %{pane_view: view, cursor: cursor})
        field.decorate.(filler)
        assert offsets(field.left) == {0, y}
      end
    end
  end

  test "a document left unwrapped comes back at the same line, wrapped" do
    long = for i <- 1..100, line <- ["head #{i}", String.duplicate("words ", 60)], do: line
    field = stored_field(long, %{wrap_mode: :word})

    top_line = fn ->
      {_, y} = offsets(field.left)
      shown = state(field.left)
      {line, _} = Renderer.display_to_source_cursor(shown, {trunc(y / 20) + 1, 1})
      line
    end

    # As a comparison has it; scrolled there, which is when a view is stored.
    put(field.left, {:update_settings, %{wrap_mode: :none}})
    wheel(field.left, 0, -20)
    line = top_line.()
    assert line > 20
    :sys.get_state(field.store)
    view = List.last(views())

    # Another document, and the comparison ends before this one is back.
    field.show.("b", code(30), %{pane_view: %{offset_x: 0, offset_y: 0, folds: []}})
    put(field.left, {:update_settings, %{wrap_mode: :word}})
    field.show.("a", long, %{pane_view: view})
    assert top_line.() == line
  end

  test "folds that come from the store above the view leave its top line there" do
    lines = code(100)
    field = stored_field(lines, %{first_visible_line: 100})
    assert offsets(field.left) == {0, 99 * 20}
    # A field that is new hears of the document's folds with its first text.
    field.show.("a", lines, %{pane_view: %{folds: [1, 4]}})
    assert state(field.left).folds == MapSet.new([1, 4])
    {row, 1} = Renderer.source_to_display_cursor(state(field.left), {100, 1})
    assert row < 100
    assert offsets(field.left) == {0, (row - 1) * 20}
  end

  test "a view the caret took somewhere is stored too, and one that stayed is not" do
    lines = Enum.map(1..300, &"line #{&1}")
    field = stored_field(lines, %{focused: true})
    field.show.("a", lines, %{cursor: %{line: 200, col: 1}})
    :sys.get_state(field.left)
    :sys.get_state(field.store)
    {0, y} = offsets(field.left)
    assert y > 0
    assert [%{offset_y: ^y}] = views()
    field.show.("a", lines, %{cursor: %{line: 199, col: 1}})
    :sys.get_state(field.left)
    :sys.get_state(field.store)
    assert views() == []
  end

  describe "a linked field, unfocused," do
    test "keeps its top line when the decorations go: there is nothing to be level with" do
      pair = start_pair(%{initial_cursor: {1, 1}})
      put(pair.left, {:set_decorations, decorations(%{fill: %{10 => 7}})})
      put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 1000}})
      put(pair.left, {:set_decorations, nil})
      assert offsets(pair.left) == {0, 1000 - 7 * 20}
    end

    test "forgets where a link wanted it when linking starts" do
      pair = start_pair(%{scroll_link: false})
      put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 400}})
      wheel(pair.left, 0, -5)
      {0, y} = offsets(pair.left)
      put(pair.left, {:update_settings, %{scroll_link: true}})
      put(pair.left, {:set_decorations, decorations(%{fill: %{2 => 3}})})
      assert offsets(pair.left) == {0, y + 60}
    end
  end

  test "wrap and folding, turned off and on, keep the line at the top" do
    long = Enum.map_join(1..120, "\n", &"head #{&1} #{String.duplicate("word ", 40)}\n  body")

    pair =
      start_pair(%{initial_text: long, wrap_mode: :word, folds: [3, 9, 41], scroll_link: false})

    put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 3_000}})

    top = fn ->
      left = state(pair.left)
      row = trunc(left.scroll.offset_y / 20) + 1
      left |> Renderer.display_to_source_cursor({row, 1}) |> elem(0)
    end

    line = top.()
    assert line > 41
    put(pair.left, {:update_settings, %{wrap_mode: :none, folding: false}})
    assert top.() == line
    put(pair.left, {:update_settings, %{wrap_mode: :word, folding: true}})
    assert top.() == line
  end

  test "a wrapped view that is made narrower, unwrapped and put back is on the same row" do
    long = Enum.map_join(1..120, "\n", &"head #{&1} #{String.duplicate("word ", 90)}")
    pair = start_pair(%{initial_text: long, wrap_mode: :word, scroll_link: false})
    frame = state(pair.left).frame
    narrow = Widgex.Frame.new(pin: frame.pin.point, size: {250, frame.size.height})

    top = fn ->
      left = state(pair.left)
      Renderer.display_to_source_cursor(left, {trunc(left.scroll.offset_y / 20) + 1, 1})
    end

    # In the middle of a line, which no row begins with at every width.
    for y <- [3_020, 3_040, 3_060] do
      put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: y}})
      {line, col} = top.()
      put(pair.left, {:update_settings, %{frame: narrow}})
      assert {^line, narrow_col} = top.()
      assert narrow_col <= col
      put(pair.left, {:update_settings, %{wrap_mode: :none}})
      assert top.() == {line, 1}
      put(pair.left, {:update_settings, %{wrap_mode: :word}})
      put(pair.left, {:update_settings, %{frame: frame}})
      assert top.() == {line, col}
      assert offsets(pair.left) == {0, y}
    end
  end

  test "a view moved to keep the caret in sight goes back when there is room again" do
    long = Enum.map_join(1..120, "\n", &"head #{&1} #{String.duplicate("word ", 60)}")
    pair = start_pair(%{initial_text: long, wrap_mode: :word, scroll_link: false})
    frame = state(pair.left).frame
    narrow = Widgex.Frame.new(pin: frame.pin.point, size: {300, frame.size.height})
    put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 2_000}})
    {last, _} = Renderer.display_to_source_cursor(state(pair.left), {100 + 18, 1})
    put(pair.left, {:go_to, {last, 1}})
    put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 2_000}})
    put(pair.left, {:update_settings, %{frame: narrow}})
    {0, moved} = offsets(pair.left)
    assert ScenicWidgets.TextField.State.cursor_on_screen?(state(pair.left))
    put(pair.left, {:update_settings, %{frame: frame}})
    assert offsets(pair.left) == {0, 2_000}
    # But not when the user has gone elsewhere since.
    put(pair.left, {:update_settings, %{frame: narrow}})
    assert offsets(pair.left) == {0, moved}
    wheel(pair.left, 0, -40)
    put(pair.left, {:update_settings, %{frame: frame}})
    refute offsets(pair.left) == {0, 2_000}
  end

  test "a header over the view, taken away again, leaves it to the pixel" do
    pair = start_pair(%{scroll_link: false})
    frame = state(pair.left).frame
    {width, height} = frame.size.box
    lower = Widgex.Frame.new(pin: frame.pin.point, size: {width, height - 26})
    put(pair.left, {:go_to, {59, 1}})
    # The caret's line is the last one that is all in sight.
    put(pair.left, {:scroll_to, %{offset_x: 0, offset_y: 59 * 20 - height + 7}})
    before = offsets(pair.left)
    put(pair.left, {:update_settings, %{frame: lower}})
    assert offsets(pair.left) != before
    put(pair.left, {:update_settings, %{frame: frame}})
    assert offsets(pair.left) == before
  end

  test "report_scroll says where the field is, moved or not" do
    pair = start_pair()
    put(pair.left, :report_scroll)
    settle(pair)
    assert events() == [{:scrolled, :left, %{offset_x: 0, offset_y: 0}}]
  end

  describe "go_to" do
    test "puts the caret there and the line in the middle, though it was in sight" do
      pair = start_pair()

      for line <- [150, 152] do
        put(pair.left, {:go_to, {line, 1}})
        settle(pair)
        assert state(pair.left).cursor == {line, 1}
        {0, y} = offsets(pair.left)
        assert abs((line - 1) * 20 + 10 - (y + 200)) <= 20
        assert offsets(pair.right) == {0, y}
      end
    end

    test "store-backed: asks the store, and centres on its answer and on no other" do
      lines = Enum.map(1..300, &"line #{&1}")
      field = stored_field(lines)
      put(field.left, {:go_to, {150, 1}})
      assert_receive {:store, {:action, [{:set_cursor, {150, 1}}]}}
      # A snapshot that was already on its way.
      field.show.("a", lines, %{})
      assert offsets(field.left) == {0, 0}
      field.show.("a", lines, %{cursor: %{line: 150, col: 1}})
      {0, y} = offsets(field.left)
      assert abs(149 * 20 + 10 - (y + 200)) <= 20
      # And only once.
      wheel(field.left, 0, 3)
      {0, moved} = offsets(field.left)
      field.show.("a", lines, %{cursor: %{line: 150, col: 1}})
      assert offsets(field.left) == {0, moved}
    end
  end

  test "keys that are the host's are left to it" do
    pair = start_pair(%{focused: true, host_keys: [{:key_down, [:alt]}]})
    Process.sleep(100)
    key(pair.left, :key_down, [:alt])
    assert state(pair.left).cursor == {1, 1}
    key(pair.left, :key_down)
    assert state(pair.left).cursor == {2, 1}
    put(pair.left, {:update_settings, %{host_keys: []}})
    key(pair.left, :key_down, [:alt])
    assert state(pair.left).cursor == {3, 1}
  end

  describe "read_only" do
    @edits [
      {:codepoint, {"x", []}},
      {:key, {:key_enter, 1, []}},
      {:key, {:key_backspace, 1, []}},
      {:key, {:key_delete, 1, []}},
      {:key, {:key_x, 1, [:ctrl]}},
      {:key, {:key_v, 1, [:ctrl]}},
      {:key, {:key_s, 1, [:ctrl]}},
      {:key, {:key_h, 1, [:ctrl]}}
    ]

    # Direct mode ignores Tab, and has nothing to undo.
    @store_edits [
      {:key, {:key_tab, 1, []}},
      {:key, {:key_tab, 1, [:shift]}},
      {:key, {:key_z, 1, [:ctrl]}},
      {:key, {:key_z, 1, [:ctrl, :shift]}},
      {:key, {:key_y, 1, [:ctrl]}}
    ]

    test "a field with its own text keeps it, and says each time it refused" do
      pair = start_pair(%{read_only: true, initial_cursor: {2, 3}})
      put(pair.left, :focus)
      Process.sleep(100)
      settle(pair)
      events()
      before = state(pair.left)
      key(pair.left, :key_right, [:shift])

      for edit <- @edits do
        input(pair.left, edit)
        settle(pair)
        assert [{:read_only_edit_attempt, :left, _what}] = events(), "for #{inspect(edit)}"
      end

      assert state(pair.left).lines == before.lines
      assert state(pair.left).focused
      # The selection made first is still there to copy.
      assert state(pair.left).selection == {{2, 3}, {2, 4}}
      key(pair.left, :key_down)
      assert {3, _col} = state(pair.left).cursor
    end

    test "no edit reaches the store, and everything else does" do
      source = :"text_#{System.unique_integer([:positive])}"
      {:ok, store} = Store.start_link([source])
      lines = Enum.map(1..50, &"line #{&1}")
      snapshot = %{uuid: "a", data: lines, cursor: %{line: 2, col: 1}, selection: nil}
      :ok = Store.publish(store, source, snapshot)
      :sys.get_state(Scenic.PubSub)

      pair =
        start_pair(%{
          read_only: true,
          focused: true,
          input_mode: :store_backed,
          source: source,
          dispatch: store
        })

      for edit <- @edits ++ @store_edits do
        input(pair.left, edit)
        settle(pair)
        assert [{:read_only_edit_attempt, :left, _what}] = events(), "for #{inspect(edit)}"
      end

      :sys.get_state(store)
      refute_received {:store, {:action, _}}

      for {input, action} <- [
            {{:key, {:key_left, 1, []}}, {:move_cursor, :left, 1}},
            {{:key, {:key_right, 1, [:shift]}}, {:select_text, :right, 1}},
            {{:key, {:key_pagedown, 1, []}}, {:move_cursor, :down, 20}},
            {{:key, {:key_end, 1, [:shift]}}, {:select_to, :line_end}},
            {{:key, {:key_a, 1, [:ctrl]}}, :select_all},
            {{:key, {:key_c, 1, [:ctrl]}}, {:copy, :selection}},
            {{:key, {:key_f3, 1, []}}, :find_next},
            {{:cursor_button, {:btn_left, 1, [], {64, 30}}}, {:set_cursor, {2, 1}}},
            {{:cursor_pos, {112, 30}}, {:select_range, {2, 1}, {2, 5}}}
          ] do
        input(pair.left, input)
        assert_receive {:store, {:action, [^action]}}
      end

      # What was refused is named: the host may do it to something else.
      for {edit, what} <- [
            {{:key, {:key_s, 1, [:ctrl]}}, :save},
            {{:key, {:key_z, 1, [:ctrl]}}, :undo},
            {{:key, {:key_h, 1, [:ctrl]}}, {:replace_mode_requested, :left}}
          ] do
        input(pair.left, edit)
        settle(pair)
        assert events() == [{:read_only_edit_attempt, :left, what}]
      end

      input(pair.left, {:key, {:key_f, 1, [:ctrl]}})
      input(pair.left, {:key, {:key_g, 1, [:ctrl]}})
      settle(pair)
      assert events() == [{:find_requested, :left}, {:goto_line_requested, :left}]
    end

    test "it can be turned on and off in place" do
      pair = start_pair(%{focused: true})
      Process.sleep(100)
      put(pair.left, {:update_settings, %{read_only: true}})
      input(pair.left, {:codepoint, {"x", []}})
      assert hd(state(pair.left).lines) =~ ~r/^line 1 /
      put(pair.left, {:update_settings, %{read_only: false}})
      input(pair.left, {:codepoint, {"x", []}})
      assert hd(state(pair.left).lines) =~ ~r/^xline 1 /
    end
  end
end
