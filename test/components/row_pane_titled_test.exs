defmodule ScenicWidgets.RowPaneTitledTest do
  # A RowPane with a title: the look of a SearchPane, a panel of settings, and bars
  # over the parts of the list.
  use ExUnit.Case, async: true

  import ScenicWidgets.TestHelpers.RowPaneModels

  alias ScenicWidgets.{PaneLook, SearchPane}
  alias ScenicWidgets.RowPane.{Reducer, Renderer, Settings, State}
  alias Widgex.Frame

  @theme %{
    tones: %{good: {1, 2, 3}},
    menu_border: {9, 9, 9},
    menu_row_hover: {1, 1, 200},
    menu_row_hover_text: {255, 255, 255}
  }

  defp pane(model, extra \\ %{}) do
    frame = Frame.new(%{pin: {10, 30}, size: {Map.get(extra, :width, 300), 500}})
    theme = Map.merge(@theme, Map.get(extra, :theme, %{}))
    State.new(%{id: :pane, frame: frame, theme: theme, model: model})
  end

  defp widget(state, id), do: Enum.find(State.header_widgets(state), &(&1.id == id))
  defp middle(rect), do: {rect.x + rect.w / 2, rect.y + rect.h / 2}

  # As the pane does it, but for shutting the settings on a press elsewhere.
  defp click(state, point) do
    case State.hit_test(state, point) do
      hit when hit == :panel or elem(hit, 0) in [:setting, :bar] -> Settings.press(state, hit)
      hit -> Reducer.click(state, hit)
    end
  end

  defp open(state), do: state |> Settings.open(true) |> elem(0)

  # The middle of a part of the open panel, by its name.
  defp setting(state, part) do
    {_, x, y, w, h, _, _} = Enum.find(Settings.names(state), &(elem(&1, 0) == {:setting, part}))
    {x + w / 2, y + h / 2}
  end

  defp press(state, part), do: Settings.press(state, State.hit_test(state, setting(state, part)))

  # The fill of the box the close is lit with, and what its cross is drawn in.
  defp close_drawn(state) do
    %{x: x, y: y} = widget(state, :close)
    all = Map.values(Renderer.render(state).primitives)

    lit =
      for %{module: Scenic.Primitive.RoundedRectangle, transforms: %{translate: {^x, ^y}}} = p <-
            all,
          do: p.styles.fill

    {cx, cy} = middle(widget(state, :close))

    cross =
      for %{module: Scenic.Primitive.Line, data: {{x1, y1}, {x2, y2}}} = p <- all,
          (x1 + x2) / 2 == cx and (y1 + y2) / 2 == cy,
          uniq: true,
          do: elem(p.styles.stroke, 1)

    {lit, cross}
  end

  test "the close is lit as a menu's row is, with a title and without" do
    for header <- [%{title: "PICK", close?: true}, %{title: nil, close?: true}] do
      state = pane(titled([row(1)], header))
      {lit, [plain]} = close_drawn(state)
      assert lit == []

      {[lit], [cross]} = close_drawn(Reducer.hover(state, middle(widget(state, :close))))
      assert inspect(lit) =~ "1, 1, 200"
      assert inspect(cross) =~ "255, 255, 255"
      assert cross != plain
    end
  end

  defp texts(state) do
    for %{module: Scenic.Primitive.Text, data: text} <-
          Map.values(Renderer.render(state).primitives),
        do: text
  end

  test "the close is where a SearchPane of that width has it, and the gear is beside it" do
    state = pane(titled([row(1)]))

    search =
      SearchPane.State.new(%{
        id: :search,
        frame: state.frame,
        theme: Map.take(state.theme, [:row_height, :padding, :small_font_size, :font_size])
      })

    close = Enum.find(SearchPane.State.header_widgets(search), &(&1.id == :close))
    place = &Map.take(&1, [:x, :y, :w, :h])
    assert place.(widget(state, :close)) == place.(close)

    gear = widget(state, :gear)
    assert {gear.y, gear.w, gear.h} == {close.y, close.w, close.h}
    assert gear.x + gear.w < close.x
    assert widget(state, :title).text == "MY ROWS"
    assert State.hit_test(state, middle(gear)) == :gear
    assert State.hit_test(state, middle(widget(state, :title))) == nil
  end

  test "without settings there is no gear, and without a title the pane is as it was" do
    assert widget(pane(titled([], %{settings: []})), :gear) == nil
    plain = pane(model([row(1)]))
    assert widget(plain, :title) == nil and widget(plain, :gear) == nil
  end

  test "the choice is as wide as the pane, and its names under each other where they do not fit" do
    state = pane(titled([]))
    [mine, theirs] = for id <- [:mine, :theirs], do: widget(state, {:option, id})
    assert mine.y == theirs.y and mine.w == theirs.w
    assert mine.x == state.theme.padding
    assert theirs.x + theirs.w == 300 - state.theme.padding

    narrow = pane(titled([]), %{width: 110})
    [mine, theirs] = for id <- [:mine, :theirs], do: widget(narrow, {:option, id})
    assert mine.x == theirs.x and theirs.y == mine.y + mine.h
    assert State.header_height(narrow) > State.header_height(state)
  end

  describe "the settings" do
    test "each says what it is asked to be" do
      state = open(pane(titled([])))
      assert {_, [{:setting, :all, true}]} = press(state, :all)
      assert {_, [{:setting, :edit, :activate}]} = press(state, :edit)
      assert {_, [{:setting, :look, :list}]} = press(state, {:look, :list})
      assert {_, []} = press(state, {:look, :tree})

      {opened, []} = press(state, :order)
      assert opened.settings_select == :order

      assert {%{settings_select: nil}, [{:setting, :order, :size}]} =
               press(opened, {:order, :size})

      assert {%{settings_select: nil}, []} = press(opened, :order)
      # On its name it is the other of the two.
      y = elem(setting(state, :look), 1)
      layout = Settings.layout(state)
      assert {:setting, :look, nil} = hit = State.hit_test(state, {layout.x + 20, y})
      assert {_, [{:setting, :look, :list}]} = Settings.press(state, hit)
    end

    test "are over the rows, and shut by the gear and by Escape" do
      state = pane(titled(Enum.map(1..40, &row/1)))
      {state, [{:settings_open, true}]} = click(state, middle(widget(state, :gear)))
      assert {:setting, :edit, nil} = State.hit_test(state, setting(state, :edit))
      assert {%{settings_open?: false}, [{:settings_open, false}]} = Reducer.key(state, :key_esc)
      assert {%{settings_open?: false}, _} = click(state, middle(widget(state, :gear)))
      assert {_, [{:escape}]} = Reducer.key(pane(titled([])), :key_esc)
    end

    test "have room for their words in a narrow pane, and are in it at the left" do
      state = open(pane(titled([]), %{width: 160}))
      layout = Settings.layout(state)
      assert layout.x >= 0 and layout.x + layout.width > 160
      bounds = Map.fetch!(layout.items, :look)
      label = String.length("Show as") * State.advance_px(state, state.theme.small_font_size)

      track =
        ScenicWidgets.Menu.Dropdown.segmented_track_width(
          Enum.at(state.header.settings, 1),
          PaneLook.dropdown_theme(state.theme)
        )

      assert 8 + label < bounds.width - 8 - track

      assert %{x: x, y: y, width: _, height: _} = Settings.rect(state)
      assert {x, y} == {10 + layout.x, 30 + layout.y}
      assert Settings.rect(pane(titled([]))) == nil
    end
  end

  describe "a bar over a part" do
    defp parts(extra \\ %{}) do
      pane(titled([section(:one, 2, extra), row(1), row(2), section(:two, 0, %{actions: []})]))
    end

    test "has what opens it at the far right, and its buttons beside that" do
      layout = State.row_layout(parts(), 0)
      assert layout.toggle.x + layout.toggle.w == 300 - 8
      assert [%{id: :add} = add] = layout.actions
      assert add.x + add.w <= layout.toggle.x and layout.actions_shown?
      assert layout.label_x == 8
      assert [%{text: "2"}] = layout.trailing
    end

    test "is opened and shut by a click anywhere on it, but not on a button" do
      state = parts()
      top = State.header_height(state)
      y = top + State.row_height(state) / 2
      assert {_, [{:toggle, {:section, :one}}]} = click(state, {20, y})
      assert {_, [{:toggle, {:section, :one}}]} = click(state, {285, y})
      [add] = State.row_layout(state, 0).actions
      assert {_, [{:action, {:section, :one}, :add}]} = click(state, {add.x + 3, y})
    end

    test "is shut and left with the keys, as a branch is" do
      state = State.put_cursor(parts(), 2)
      {state, []} = Reducer.key(state, :key_left)
      assert State.cursor_row(state).id == {:section, :one}
      assert {_, [{:toggle, {:section, :one}}]} = Reducer.key(state, :key_left)
      {in_it, []} = Reducer.key(state, :key_right)
      assert State.cursor_row(in_it).id == 1
      shut = State.put_cursor(parts(%{expanded?: false}), 0)
      assert {^shut, []} = Reducer.key(shut, :key_left)
      assert {_, [{:toggle, _}]} = Reducer.key(shut, :key_right)
      assert {_, [{:toggle, _}]} = Reducer.key(shut, :key_enter)
    end

    test "keeps its name where there is no room for the rest" do
      wide = %{trailing: [%{text: String.duplicate("9", 60), tone: :dim}]}
      assert [] = State.row_layout(parts(wide), 0).trailing
    end
  end

  test "what is under a name can be after it, and the rows are one line high" do
    rows = [row(1, %{label: "a.ex", sublabel: "lib"})]
    state = pane(titled(rows))
    assert State.row_height(state) == state.theme.row_height
    layout = State.row_layout(state, 0)
    assert layout.sublabel_x > layout.label_x + layout.label_width
    assert layout.sublabel == "lib"
    under = pane(%{titled(rows) | sublabels: :under})
    assert State.row_height(under) > state.theme.row_height
  end

  test "badges can have the column of the triangles, and the names are in line" do
    rows = [
      row(1, %{kind: :branch, expanded?: true}),
      row(2, %{badge: %{text: "M", tone: :good}}),
      row(3)
    ]

    state = pane(titled(rows), %{theme: %{badges: :column, chevron: 18, row_padding: 10}})
    assert for(i <- 0..2, do: State.row_layout(state, i).label_x) == [28, 28, 28]
    assert State.row_layout(state, 1).badge_x < 28
    # Without a branch among them too.
    flat = pane(titled(tl(rows)), %{theme: %{badges: :column, chevron: 18, row_padding: 10}})
    assert State.row_layout(flat, 0).label_x == 28
  end

  test "a long word about something is in as many lines as the pane needs" do
    state = pane(titled([]))
    hovered = Reducer.hover(state, middle(widget(state, {:option, :mine})))
    assert "Those of mine" in texts(hovered) and "and no more" in texts(hovered)
    assert State.fold(state, String.duplicate("word ", 20)) =~ "\n"
  end

  test "a row is brought to a height in the list, or as near as can be" do
    state = pane(titled(Enum.map(1..100, &row/1)))
    h = State.row_height(state)
    assert State.show_at(state, 11, -5).scroll.offset_y == 10 * h + 5
    assert State.show_at(state, 1, 40).scroll.offset_y == 0
    body = State.body_frame(state).size.height
    assert State.show_at(state, 100, 0).scroll.offset_y == 100 * h - body
    assert State.show_at(state, :gone, 0) == state
  end

  test "drawn piece by piece it is what it is drawn all at once" do
    :rand.seed(:exsss, {1, 2, 3})
    rows = [section(:one, 30) | Enum.map(1..30, &row/1)]
    state = pane(titled(rows))

    Enum.reduce(1..150, {state, Renderer.render(state)}, fn step, {old, graph} ->
      point = {:rand.uniform(340), :rand.uniform(500)}

      new =
        case :rand.uniform(6) do
          1 -> old |> Settings.open(not old.settings_open?) |> elem(0)
          2 -> old |> click(point) |> elem(0)
          3 -> Reducer.wheel(old, Enum.random([-2, 1]), point)
          _ -> Reducer.hover(old, point)
        end

      graph = Renderer.update(graph, old, new)

      # The filter field has none here, so all of it can be compared.
      count =
        &(Map.values(&1.primitives)
          |> Enum.reject(fn p -> p.module == Scenic.Primitive.Group end)
          |> Enum.frequencies_by(fn p -> {p.id, p.module, p.data, p.styles, p.transforms} end))

      assert count.(graph) == count.(Renderer.render(new)), "step #{step}"
      {new, graph}
    end)
  end
end
