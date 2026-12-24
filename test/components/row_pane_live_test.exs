defmodule ScenicWidgets.RowPaneLiveTest do
  # The pane as a running component in a driverless ViewPort: input goes in
  # where a driver puts it, and what the parent hears is what is checked.
  use ExUnit.Case, async: false

  import ScenicWidgets.TestHelpers.RowPaneModels

  alias ScenicWidgets.RowPane
  alias ScenicWidgets.RowPane.State
  alias Widgex.Frame

  # Where the parent puts the pane.
  @pin {40, 60}

  defmodule Host do
    use Scenic.Scene

    def init(scene, {test, data}, _opts) do
      graph = graph(data)
      send(test, {:host, self(), scene.viewport})
      {:ok, scene |> assign(test: test, graph: graph) |> push_graph(graph)}
    end

    defp graph(data) do
      Scenic.Graph.build()
      |> RowPane.add_to_graph(data, id: :pane, translate: data.frame.pin.point)
    end

    def handle_event(event, _from, scene) do
      send(scene.assigns.test, {:event, event})
      {:noreply, scene}
    end

    def handle_call({:put, value}, _from, scene),
      do: {:reply, put_child(scene, :pane, value), scene}

    # The same component with new params, as Scenic tells them apart: by name.
    def handle_call({:push, data}, _from, scene) do
      graph =
        Scenic.Graph.modify(scene.assigns.graph, :pane, fn %{data: {module, _old, name}} = p ->
          Scenic.Primitive.put(p, {module, data, name})
        end)

      {:reply, :ok, push_graph(scene, graph)}
    end

    def handle_call(:pane, _from, scene) do
      {:ok, [pid]} = child(scene, :pane)
      {:reply, pid, scene}
    end
  end

  setup_all do
    {:ok, _} = Application.ensure_all_started(:scenic)
    {:ok, _} = Application.ensure_all_started(:scenic_widget_contrib)
    start_supervised!({Scenic.PubSub, []})
    :ok
  end

  defp data(model, extra \\ %{}) do
    Map.merge(
      %{
        id: :my_rows,
        frame: Frame.new(%{pin: @pin, size: {300, 500}}),
        theme: %{tones: %{good: {1, 2, 3}}},
        model: model
      },
      extra
    )
  end

  defp start(model, extra \\ %{}) do
    {:ok, _} =
      Scenic.ViewPort.start_link(
        name: :"row_pane_#{System.unique_integer([:positive])}",
        size: {800, 600},
        theme: :dark,
        default_scene: {Host, {self(), data(model, extra)}},
        drivers: []
      )

    assert_receive {:host, host, viewport}, 2_000
    pane = GenServer.call(host, :pane)
    ctx = %{host: host, viewport: viewport, pane: pane}
    settle(ctx)
    ctx
  end

  defp field(ctx) do
    {:ok, [pid]} = Scenic.Scene.child(:sys.get_state(ctx.pane), :row_pane_filter_field)
    pid
  end

  defp state(ctx), do: :sys.get_state(ctx.pane).assigns.state
  defp field_state(ctx), do: :sys.get_state(field(ctx)).assigns.state

  defp put(ctx, value) do
    :ok = GenServer.call(ctx.host, {:put, value})
    settle(ctx)
  end

  defp send_input(ctx, input) do
    :ok = Scenic.ViewPort.Input.send(ctx.viewport, input)
    settle(ctx)
  end

  # Input goes viewport, pane, field, and what comes of it back up.
  defp settle(ctx) do
    for _ <- 1..3 do
      :sys.get_state(ctx.viewport.pid)
      if state(ctx).header.filter, do: field_state(ctx)
      state(ctx)
      :sys.get_state(ctx.host)
    end

    :ok
  end

  defp key(ctx, key, mods \\ []), do: send_input(ctx, {:key, {key, 1, mods}})

  defp type(ctx, text) do
    for char <- String.graphemes(text) do
      # As a driver does it, and without waiting for the last one.
      :ok = Scenic.ViewPort.Input.send(ctx.viewport, {:codepoint, {char, []}})
    end

    settle(ctx)
  end

  defp click(ctx, point) do
    send_input(ctx, {:cursor_pos, point})
    send_input(ctx, {:cursor_button, {:btn_left, 1, [], point}})
    send_input(ctx, {:cursor_button, {:btn_left, 0, [], point}})
  end

  # Clicks by name, where the semantic layer says the thing is.
  defp click_name(ctx, name) do
    %{left: x, top: y, width: w, height: h} = entry(ctx, name).screen_bounds
    click(ctx, {x + w / 2, y + h / 2})
  end

  defp entry(ctx, name) do
    [{^name, key}] = :ets.lookup(ctx.viewport.semantic_index, name)
    [{^key, entry}] = :ets.lookup(ctx.viewport.semantic_table, key)
    entry
  end

  defp named?(ctx, name), do: :ets.lookup(ctx.viewport.semantic_index, name) != []

  defp events(acc \\ []) do
    receive do
      {:event, event} -> events([event | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp rows(range), do: Enum.map(range, &row/1)

  test "everything drawn can be clicked by name" do
    action = %{id: :drop, glyph: "x", tooltip: "Drop it"}

    rows = [
      row({:dir, "lib"}, %{kind: :branch, expanded?: true, label: "lib"}),
      row("lib/a.ex", %{
        depth: 1,
        check: false,
        actions: [action],
        badge: %{text: "M", tone: :good}
      })
    ]

    ctx = start(model(rows))

    for {name, event} <- [
          {:row_pane_row_dir_lib, {:row_pane, :toggle, {:dir, "lib"}}},
          {:row_pane_toggle_dir_lib, {:row_pane, :toggle, {:dir, "lib"}}},
          {:"row_pane_row_lib/a.ex", {:row_pane, :activate, "lib/a.ex"}},
          {:"row_pane_check_lib/a.ex", {:row_pane, :check, "lib/a.ex", true}},
          {:"row_pane_action_drop_lib/a.ex", {:row_pane, :action, "lib/a.ex", :drop}},
          {:row_pane_header_base, {:row_pane, :header, :base}},
          {:row_pane_header_tree, {:row_pane, :header, :tree}},
          {:row_pane_close, {:row_pane, :close}}
        ] do
      click_name(ctx, name)
      # Once each: a click is never delivered twice.
      assert Enum.reject(events(), &(&1 == {:focus_taken, :my_rows})) == [event]
    end

    assert entry(ctx, :"row_pane_row_lib/a.ex").value == "M"
  end

  test "of two panes each is told by its own tag, in what it says and what it is called" do
    header = %{
      bare()
      | lines: [%{text: "Path", tone: :dim, id: :path}],
        close?: true
    }

    go = %{id: :go, label: "Go", tone: :text, enabled?: true, tooltip: "Off it goes"}
    model = model(rows(1..3), %{header: Map.put(header, :actions, [go])})
    ctx = start(model, %{tag: :other})

    for {name, event} <- [
          {:other_row_2, {:other, :activate, 2}},
          {:other_header_go, {:other, :header, :go}},
          {:other_header_path, {:other, :header, :path}},
          {:other_close, {:other, :close}}
        ] do
      click_name(ctx, name)
      assert Enum.reject(events(), &(&1 == {:focus_taken, :my_rows})) == [event]
    end

    refute named?(ctx, :row_pane_row_2)
    assert entry(ctx, :other_header_go).label == "Go"
  end

  test "an action's key acts on the row under the cursor, and only with its modifiers" do
    drop = %{id: :drop, glyph: "x", tooltip: "Drop it", key: :key_k}
    rows = [row(1, %{actions: [drop]}), row(2, %{actions: [drop]}), row(3)]
    ctx = start(model(rows), %{focused: true})

    key(ctx, :key_down)
    key(ctx, :key_down)
    key(ctx, :key_k, [:alt, :ctrl])
    assert events() == [{:row_pane, :action, 2, :drop}]
    # A key that repeats is one press; without both modifiers it is no action;
    # and a row may have none.
    send_input(ctx, {:key, {:key_k, 2, [:ctrl, :alt]}})
    key(ctx, :key_k, [:ctrl])
    key(ctx, :key_k, [:ctrl, :alt, :shift])
    key(ctx, :key_down)
    key(ctx, :key_k, [:ctrl, :alt])
    assert events() == []
  end

  test "the model's key ticks the row under the cursor, if it has a box" do
    rows = [row(1, %{check: true}), row(2, %{check: :mixed}), row(3)]
    ctx = start(model(rows, %{check_key: :key_v}), %{focused: true})

    for _ <- rows do
      key(ctx, :key_down)
      key(ctx, :key_v, [:alt, :ctrl])
    end

    key(ctx, :key_v)
    assert events() == [{:row_pane, :check, 1, false}, {:row_pane, :check, 2, true}]
  end

  test "only rows on screen have names, and they go when the rows do" do
    ctx = start(model(rows(1..1_000)))
    assert named?(ctx, :row_pane_row_1)
    refute named?(ctx, :row_pane_row_900)
    put(ctx, {:select, 900})
    refute named?(ctx, :row_pane_row_1)
    click_name(ctx, :row_pane_row_900)
    assert {:row_pane, :activate, 900} in events()

    put(
      ctx,
      {:set_model, model([], %{empty: %{text: "None", action: %{id: :all, label: "All"}}})}
    )

    refute named?(ctx, :row_pane_row_900)
    click_name(ctx, :row_pane_header_all)
    assert events() == [{:row_pane, :header, :all}]
  end

  test "keys do nothing until the pane is focused, and nothing after it is blurred" do
    ctx = start(model(rows(1..10)))
    key(ctx, :key_down)
    type(ctx, "x")
    assert state(ctx).cursor == nil

    put(ctx, :focus)
    key(ctx, :key_down)
    key(ctx, :key_down)
    key(ctx, :key_enter)
    key(ctx, :key_space)
    type(ctx, " ")
    key(ctx, :key_esc)

    assert events() == [
             {:row_pane, :activate, 2},
             {:row_pane, :preview, 2},
             {:row_pane, :escape}
           ]

    put(ctx, :blur)
    key(ctx, :key_down)
    key(ctx, :key_enter)
    type(ctx, "x")
    assert state(ctx).cursor == 1
    assert events() == []
  end

  test "typing on the rows goes to the filter, every character once and in order" do
    ctx = start(model(rows(1..10)), %{focused: true})
    type(ctx, "the quick brown fox")
    assert field_state(ctx).lines == ["the quick brown fox"]
    assert List.last(events()) == {:row_pane, :filter_changed, "the quick brown fox"}
    assert entry(ctx, :row_pane_filter).value == "the quick brown fox"

    # The field has the editing keys, the rows the ones it has no use for.
    key(ctx, :key_left)
    key(ctx, :key_backspace)
    assert events() == [{:row_pane, :filter_changed, "the quick brown fx"}]
    key(ctx, :key_down)
    assert state(ctx).keys == :rows
    refute field_state(ctx).focused
    key(ctx, :key_down)
    key(ctx, :key_space)
    assert [{:row_pane, :preview, _id}] = events()

    key(ctx, :key_backspace)
    assert events() == [{:row_pane, :filter_changed, "the quick brown x"}]
    key(ctx, :key_tab)
    assert state(ctx).keys == :rows
    key(ctx, :key_tab)
    assert field_state(ctx).focused
  end

  test "a click in the filter places the caret, and a drag selects" do
    ctx = start(model(rows(1..10)), %{filter_text: "abcdef"})
    %{left: x, top: y} = entry(ctx, :row_pane_filter).screen_bounds
    click(ctx, {x + 1, y + 14})
    assert events() == [{:focus_taken, :my_rows}]
    type(ctx, "_")
    assert events() == [{:row_pane, :filter_changed, "_abcdef"}]

    send_input(ctx, {:cursor_button, {:btn_left, 1, [], {x + 1, y + 14}}})
    send_input(ctx, {:cursor_pos, {x + 200, y + 14}})
    send_input(ctx, {:cursor_button, {:btn_left, 0, [], {x + 200, y + 300}}})
    type(ctx, "z")
    assert events() == [{:row_pane, :filter_changed, "z"}]

    # Released: the pointer is back on the rows.
    send_input(ctx, {:cursor_pos, {x + 50, y + 100}})
    assert {:row, _, _} = state(ctx).hovered
  end

  test "the host's own change of the filter is not reported back" do
    ctx = start(model(rows(1..10)), %{focused: true})
    type(ctx, "abc")
    events()
    put(ctx, {:set_filter, ""})
    assert field_state(ctx).lines == [""]
    assert events() == []
    type(ctx, "d")
    assert events() == [{:row_pane, :filter_changed, "d"}]
  end

  test "a new model leaves the filter field, its text and the focus alone" do
    ctx = start(model(rows(1..10)), %{focused: true})
    type(ctx, "ab")
    before = field(ctx)
    put(ctx, {:set_model, model(rows(1..5), %{busy?: true})})
    put(ctx, {:update_frame, Frame.new(%{pin: @pin, size: {400, 300}})})
    put(ctx, {:set_theme, %{text: {9, 9, 9}}})
    type(ctx, "c")
    assert field(ctx) == before
    assert field_state(ctx).lines == ["abc"]
    assert field_state(ctx).frame.size.width == State.filter_rect(state(ctx)).w
  end

  test "new params from the parent's graph update the pane in place, input asked for once" do
    ctx = start(model(rows(1..10)), %{focused: true})
    type(ctx, "ab")
    :ok = GenServer.call(ctx.host, {:push, data(model(rows(1..3)))})
    settle(ctx)
    assert GenServer.call(ctx.host, :pane) == ctx.pane
    assert State.row_count(state(ctx)) == 3
    events()
    type(ctx, "c")
    assert events() == [{:row_pane, :filter_changed, "abc"}]
    key(ctx, :key_down)
    key(ctx, :key_down)
    assert state(ctx).cursor == 1
  end

  test "a header can lose its filter and get it back" do
    ctx = start(model(rows(1..10)), %{focused: true})
    type(ctx, "ab")
    put(ctx, {:set_model, model(rows(1..10), %{header: bare()})})
    key(ctx, :key_down)
    type(ctx, "c")
    key(ctx, :key_enter)
    assert {:row_pane, :activate, _id} = List.last(events())
    put(ctx, {:set_model, model(rows(1..10))})
    assert field_state(ctx).lines == ["ab"]
    type(ctx, "c")
    assert List.last(events()) == {:row_pane, :filter_changed, "abc"}
  end

  test "a row lit by the pointer goes out when the pointer leaves the pane" do
    ctx = start(model(rows(1..5)))
    {x, y} = @pin
    below_header = y + State.header_height(state(ctx)) + 5
    send_input(ctx, {:cursor_pos, {x + 50, below_header}})
    assert {:row, 0, nil} = state(ctx).hovered
    # As the viewport of the local Scenic says it; the one this repository is
    # tested against does not track the pointer.
    leave = {:cursor_leave, {700, 10}}
    send(ctx.pane, {:_input, leave, leave, :row_pane_background})
    assert state(ctx).hovered == nil
  end

  test "the wheel scrolls over the pane and nowhere else" do
    ctx = start(model(rows(1..100)))
    {x, y} = @pin
    send_input(ctx, {:cursor_scroll, {{0, -1}, {x + 100, y + 200}}})
    assert state(ctx).scroll.offset_y == 40

    for outside <- [{x - 5, y + 200}, {x + 305, y + 200}, {x + 100, y - 5}, {x + 100, y + 505}],
        do: send_input(ctx, {:cursor_scroll, {{0, -1}, outside}})

    assert state(ctx).scroll.offset_y == 40
  end

  test "the scrollbar is dragged and paged" do
    ctx = start(model(rows(1..100)))
    {x, y} = @pin
    top = y + State.header_height(state(ctx))
    bar = x + 300 - 8

    send_input(ctx, {:cursor_button, {:btn_left, 1, [], {bar, top + 10}}})
    send_input(ctx, {:cursor_pos, {bar, top + 60}})
    dragged = state(ctx).scroll.offset_y
    body = State.body_frame(state(ctx)).size.height
    assert_in_delta dragged, 50 * 2_000 / body, 15
    send_input(ctx, {:cursor_pos, {bar + 200, top - 100}})
    assert state(ctx).scroll.offset_y == 0
    send_input(ctx, {:cursor_button, {:btn_left, 0, [], {bar, top}}})
    send_input(ctx, {:cursor_pos, {x + 50, top + 60}})
    assert state(ctx).scroll.offset_y == 0

    send_input(ctx, {:cursor_button, {:btn_left, 1, [], {bar, top + body - 10}}})
    assert_in_delta state(ctx).scroll.offset_y, body, 45
    assert events() == []
  end

  test "the settings are pressed by name, and the host hears of them and where they are" do
    ctx = start(titled(rows(1..5)))
    refute named?(ctx, :row_pane_setting_all)
    click_name(ctx, :row_pane_gear)
    {x, y} = @pin

    assert [
             {:focus_taken, :my_rows},
             {:row_pane, :settings_rect, %{x: left, y: top}},
             {:row_pane, :settings_open, true}
           ] = events()

    assert left > x and top > y
    click_name(ctx, :row_pane_setting_all)
    click_name(ctx, :row_pane_setting_look_list)
    assert events() == [{:row_pane, :setting, :all, true}, {:row_pane, :setting, :look, :list}]
    click_name(ctx, :row_pane_setting_order)
    assert_receive {:event, {:row_pane, :settings_rect, %{height: _}}}
    click_name(ctx, :row_pane_setting_order_size)
    assert {:row_pane, :setting, :order, :size} in events()
    key(ctx, :key_esc)

    assert events() == [
             {:row_pane, :settings_rect, nil},
             {:row_pane, :settings_open, false}
           ]

    key(ctx, :key_esc)
    assert events() == [{:row_pane, :escape}]
  end

  test "the settings go when the pointer has left them, and not while it is on them" do
    ctx = start(titled(rows(1..5)))
    click_name(ctx, :row_pane_gear)
    send_input(ctx, {:cursor_pos, {300, 400}})
    click_name(ctx, :row_pane_gear)
    click_name(ctx, :row_pane_gear)
    Process.sleep(300)
    assert state(ctx).settings_open?
    send_input(ctx, {:cursor_pos, {100, 400}})
    assert state(ctx).settings_open?
    Process.sleep(300)
    refute state(ctx).settings_open?
  end

  test "a press elsewhere shuts the settings, and does what it does" do
    ctx = start(titled(rows(1..12)))
    click_name(ctx, :row_pane_gear)
    events()
    click_name(ctx, :row_pane_row_11)
    refute state(ctx).settings_open?
    assert {:row_pane, :activate, 11} in events()
  end

  test "a field that comes can be typed in at once, and the keys are the rows' when it goes" do
    ctx = start(titled(rows(1..5)))
    put(ctx, :focus)
    put(ctx, {:set_model, titled(rows(1..5), %{filter: %{placeholder: "filter…"}})})
    put(ctx, {:focus, :filter})
    type(ctx, "ab")
    assert state(ctx).filter_text == "ab"
    put(ctx, {:set_model, titled(rows(1..5))})
    assert state(ctx).keys == :rows
    put(ctx, {:set_filter, ""})
    events()
    key(ctx, :key_down)
    key(ctx, :key_enter)
    assert [{:row_pane, :activate, _}] = events()
  end
end
