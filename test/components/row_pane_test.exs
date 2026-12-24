defmodule ScenicWidgets.RowPaneTest do
  # The pane without a window: what it makes of a model, the keys and the mouse.
  use ExUnit.Case, async: true

  import ScenicWidgets.TestHelpers.RowPaneModels

  alias ScenicWidgets.RowPane.{Reducer, Renderer, State}
  alias Widgex.Frame

  defp pane(model, extra \\ %{}) do
    State.new(
      Map.merge(
        %{
          id: :pane,
          frame: Frame.new(%{pin: {10, 30}, size: {300, 500}}),
          theme: %{tones: %{good: {1, 2, 3}, bad: {4, 5, 6}}},
          model: model
        },
        extra
      )
    )
  end

  defp rows(range), do: Enum.map(range, &row/1)
  defp key(state, key), do: Reducer.key(state, key)

  defp press(state, keys) do
    Enum.reduce(keys, state, fn key, state ->
      {state, []} = key(state, key)
      state
    end)
  end

  # A point in the middle of a part of a row.
  defp at(state, index, rect) do
    y =
      State.header_height(state) + index * State.row_height(state) - state.scroll.offset_y +
        rect.y + rect.h / 2

    {rect.x + rect.w / 2, y}
  end

  defp at_label(state, index) do
    layout = State.row_layout(state, index)
    at(state, index, %{x: layout.label_x, y: 2, w: 4, h: 10})
  end

  defp click(state, point), do: Reducer.click(state, State.hit_test(state, point))

  defp prims(graph), do: Map.values(graph.primitives)

  defp texts(state),
    do:
      for(
        %{module: Scenic.Primitive.Text, data: text} <- prims(Renderer.render(state)),
        do: text
      )

  defp tree do
    [
      row(:lib, %{kind: :branch, expanded?: true}),
      row(:a, %{depth: 1}),
      row(:sub, %{kind: :branch, expanded?: false, depth: 1}),
      row(:test, %{kind: :branch, expanded?: true}),
      row(:t, %{depth: 1}),
      row(:top)
    ]
  end

  describe "the model" do
    test "a row missing a key, or a branch that is neither open nor shut, is refused at once" do
      ok = rows(1..500)

      assert_raise FunctionClauseError, fn ->
        pane(model(ok ++ [Map.delete(row(501), :badge)]))
      end

      assert_raise FunctionClauseError, fn ->
        pane(model(ok ++ [row(501, %{kind: :branch})]))
      end

      assert_raise KeyError, fn ->
        Renderer.render(pane(model([row(1, %{badge: %{text: "x", tone: :unheard_of}})])))
      end
    end

    test "only the rows around the viewport are drawn, however many there are" do
      small = pane(model(rows(1..100)))
      large = pane(model(rows(1..5_000)))
      assert State.visible_window(small) == State.visible_window(large)

      count = fn state -> map_size(Renderer.render(state).primitives) end
      assert count.(small) == count.(large)

      scrolled = %{large | scroll: %{large.scroll | offset_y: 2_000 * 20}}
      {first, drawn} = State.visible_window(scrolled)
      assert first < 2_000 and first + drawn > 2_000 + 19
      assert "row 2010" in texts(scrolled)
      refute "row 1" in texts(scrolled)
    end

    test "every part of a row is drawn from the model, in the tones of the theme" do
      full =
        row(:x, %{
          label: "name.ex",
          sublabel: "some/dir",
          badge: %{text: "M", tone: :good},
          trailing: [%{text: "+12", tone: :good}, %{text: "-3", tone: :bad}],
          marker: :dot,
          struck?: true,
          check: true
        })

      state = pane(model([full]))
      drawn = texts(state)
      for text <- ["name.ex", "some/dir", "M", "+12", "-3"], do: assert(text in drawn)

      layout = State.row_layout(state, 0)
      [plus, minus] = Enum.sort_by(layout.trailing, & &1.x)
      assert {plus.text, minus.text} == {"+12", "-3"}
      assert layout.check.x < layout.badge_x and layout.badge_x < layout.label_x

      fills =
        for %{module: Scenic.Primitive.Text, data: text, styles: styles} <-
              prims(Renderer.render(state)),
            text in ["M", "-3"],
            into: %{},
            do: {text, styles.fill}

      assert fills == %{
               "M" => {:color, {:color_rgba, {1, 2, 3, 255}}},
               "-3" => {:color, {:color_rgba, {4, 5, 6, 255}}}
             }
    end

    test "a sublabel makes every row two lines high" do
      plain = pane(model(rows(1..3)))
      two = pane(model([row(0, %{sublabel: "dir"}) | rows(1..3)]))
      assert State.row_height(two) > State.row_height(plain)
      assert State.hit_test(two, at_label(two, 3)) == {:row, 3, nil}
    end

    test "a long label gives way to what is right of it, and a long sublabel keeps its end" do
      long =
        row(:x, %{
          label: String.duplicate("long", 40),
          sublabel: String.duplicate("deep/", 40) <> "last",
          trailing: [%{text: "+1", tone: :good}]
        })

      state = pane(model([long]))
      layout = State.row_layout(state, 0)
      assert String.ends_with?(layout.label, "…")
      assert layout.label_x + layout.label_width <= hd(layout.trailing).x
      assert String.starts_with?(layout.sublabel, "…")
      assert String.ends_with?(layout.sublabel, "deep/last")
    end

    test "a busy pane is faded and still answers" do
      state = pane(model(rows(1..3), %{busy?: true}))

      fill =
        Enum.find_value(prims(Renderer.render(state)), fn p ->
          if p.data == "row 1", do: p.styles.fill
        end)

      assert {:color, {:color_rgba, {125, 125, 131, 255}}} = fill
      assert {_state, [{:activate, 2}]} = click(state, at_label(state, 1))
    end

    test "with no rows the message is drawn, and its action answers" do
      empty = %{text: "No row anywhere matches 'xyz'.", action: %{id: :clear, label: "Clear"}}
      state = pane(model([], %{empty: empty}))
      assert "Clear" in texts(state)
      %{lines: lines, action: rect} = State.empty_layout(state)
      assert Enum.join(lines, " ") == empty.text

      point = {rect.x + 3, State.header_height(state) + rect.y + 3}
      assert {_state, [{:header, :clear}]} = click(state, point)
      refute "Clear" in texts(pane(model(rows(1..2), %{empty: empty})))
      assert is_map(Renderer.render(pane(model([]))))
    end

    test "a header with nothing in it takes no room" do
      state = pane(model(rows(1..3), %{header: bare()}))
      assert State.header_height(state) == 0
      assert State.hit_test(state, {100, 5}) == {:row, 0, nil}
    end
  end

  describe "the mouse" do
    test "a leaf is activated, a branch toggled, wherever in the row they are clicked" do
      state = pane(model(tree()))
      assert {%{cursor: 1}, [{:activate, :a}]} = click(state, at_label(state, 1))
      assert {%{cursor: 0}, [{:toggle, :lib}]} = click(state, at_label(state, 0))
      toggle = State.row_layout(state, 2).toggle
      assert {_state, [{:toggle, :sub}]} = click(state, at(state, 2, toggle))
      assert {_state, []} = click(state, {100, 480})
    end

    test "a tick box asks for the other value" do
      state = pane(model([row(1, %{check: false}), row(2, %{check: true}), row(3)]))
      box = State.row_layout(state, 0).check
      assert {_state, [{:check, 1, true}]} = click(state, at(state, 0, box))
      assert {_state, [{:check, 2, false}]} = click(state, at(state, 1, box))
      assert {_state, [{:activate, 3}]} = click(state, at(state, 2, box))
    end

    test "a box that is neither asks to be ticked" do
      state = pane(model([row(1, %{check: :mixed})]))
      box = State.row_layout(state, 0).check
      assert {_state, [{:check, 1, true}]} = click(state, at(state, 0, box))
    end

    test "a row's actions show under the pointer, in place of its counts" do
      actions = [
        %{id: :add, glyph: "+", tooltip: "Add"},
        %{id: :drop, glyph: "x", tooltip: "Drop it"}
      ]

      state =
        pane(model([row(1, %{actions: actions, trailing: [%{text: "+9", tone: :good}]}), row(2)]))

      assert "+9" in texts(state) and "x" not in texts(state)

      [_add, drop] = State.row_layout(state, 0).actions
      point = at(state, 0, drop)
      hovered = Reducer.hover(state, point)
      assert hovered.hovered == {:row, 0, {:action, :drop}}
      assert "x" in texts(hovered) and "+9" not in texts(hovered)
      assert "Drop it" in texts(hovered)
      assert {_state, [{:action, 1, :drop}]} = click(hovered, point)
    end

    test "with actions that are always there the counts stand beside them, and give way first" do
      actions = [%{id: :undo, glyph: "x", tooltip: "Undo"}, %{id: :go, glyph: "+", tooltip: "Go"}]
      trailing = [%{text: "+12", tone: :good}, %{text: "−3", tone: :bad}]
      row = row(1, %{label: "a_file_name.ex", actions: actions, trailing: trailing})
      model = Map.put(model([row]), :actions, :always)
      state = pane(model)
      layout = State.row_layout(state, 0)
      assert layout.actions_shown?
      last = List.last(layout.trailing)
      assert last.x < hd(layout.actions).x
      for text <- ["+12", "−3", "x", "+"], do: assert(text in texts(state))
      # Hovered it is the same row, with nothing moved.
      hovered = Reducer.hover(state, at_label(state, 0))
      assert Map.delete(State.row_layout(hovered, 0), :row) == Map.delete(layout, :row)

      frame = Frame.new(%{pin: {0, 0}, size: {160, 400}})
      narrow = State.row_layout(pane(model, %{frame: frame}), 0)
      assert narrow.trailing == []
      assert String.length(narrow.label) >= 10
      assert Enum.map(narrow.actions, & &1.id) == [:undo, :go]

      # Narrower still the last one is what is left of them, until they are wanted.
      frame = Frame.new(%{pin: {0, 0}, size: {120, 400}})
      narrow = pane(model, %{frame: frame})
      layout = State.row_layout(narrow, 0)
      assert Enum.map(layout.actions, & &1.id) == [:go]
      assert String.length(layout.label) >= 6
      hovered = Reducer.hover(narrow, at_label(narrow, 0))
      assert [%{id: :undo}, go] = State.row_layout(hovered, 0).actions
      assert [^go] = layout.actions
    end

    test "a row that only says something does nothing" do
      note = row(:none, %{kind: :note, label: "Nothing here yet", sublabel: "and why"})
      state = pane(model([note, row(1)]))
      assert {state, []} = click(state, at_label(state, 0))
      for key <- [:key_enter, :key_space, :key_right], do: assert({_, []} = key(state, key))
      assert "and why" in texts(state)
    end

    test "header lines with an id, its buttons and its cross answer; other lines do not" do
      state = pane(model(rows(1..3)))

      for {id, events} <- [
            {{:line, 0}, []},
            {{:line, 1}, [{:header, :base}]},
            {{:button, :tree}, [{:header, :tree}]},
            {:close, [{:close}]}
          ] do
        w = Enum.find(State.header_widgets(state), &(&1.id == id))
        assert {_state, ^events} = click(state, {w.x + w.w / 2, w.y + w.h / 2})
      end

      button = Enum.find(State.header_widgets(state), &(&1.id == {:button, :more}))
      assert "More" in texts(Reducer.hover(state, {button.x + 2, button.y + 2}))
    end

    test "a line in parts is one line, and each part with an id answers for itself" do
      line = %{
        text: "ours  vs  theirs",
        tone: :text,
        id: nil,
        parts: [{"ours", :ours}, {"  vs  ", nil}, {"theirs", :theirs}]
      }

      header = %{bare() | lines: [line]}
      state = pane(model(rows(1..3), %{header: header}))
      parts = State.header_widgets(state)
      assert Enum.map(parts, & &1.text) == ["ours", "  vs  ", "theirs"]
      assert [%{y: y}, %{y: y}, %{y: y}] = parts

      for {w, events} <- Enum.zip(parts, [[{:header, :ours}], [], [{:header, :theirs}]]),
          do: assert({_state, ^events} = click(state, {w.x + w.w / 2, w.y + w.h / 2}))

      # A text's leading spaces are not drawn, so "vs" is put where it belongs.
      [_ours, versus, _theirs] = parts
      vs = Enum.find(prims(Renderer.render(state)), &(&1.data == "vs  "))
      assert elem(vs.transforms.translate, 0) == versus.x + versus.w / 3

      # What there is no room for is cut off, or left out.
      frame = Frame.new(%{pin: {0, 0}, size: {125, 400}})
      narrow = State.header_widgets(pane(model([], %{header: header}), %{frame: frame}))
      assert List.last(narrow).text =~ "…"
      assert Enum.all?(narrow, &(&1.x + &1.w <= 125))
    end

    test "actions with words on them stand under the lines, as many beside each other as fit" do
      actions =
        for {id, label, enabled?} <- [
              {:good, "Good", true},
              {:bad, "Bad", true},
              {:skip, "Skip", false},
              {:run, "Run a command at each…", true}
            ],
            do: %{id: id, label: label, tone: :text, enabled?: enabled?, tooltip: nil}

      header = %{bare() | lines: [%{text: "Title", tone: :text, id: nil}]}
      with_actions = &pane(%{model(rows(1..3)) | header: Map.put(header, :actions, &1)})
      state = with_actions.(actions)
      widgets = for %{id: {:action, _}} = w <- State.header_widgets(state), do: w
      assert Enum.map(widgets, & &1.id) == for(a <- actions, do: {:action, a.id})

      # The last has no room left beside the others.
      [good, bad, skip, run] = widgets
      assert good.y == bad.y and bad.y == skip.y
      assert run.y >= good.y + good.h
      assert run.x == good.x
      for w <- widgets, do: assert(w.x + w.w <= 300 - state.theme.padding)
      assert State.header_height(state) >= run.y + run.h
      assert State.header_height(state) > State.header_height(with_actions.([]))
      without = pane(model(rows(1..3), %{header: header}))
      assert State.header_height(with_actions.([])) == State.header_height(without)

      middle = fn w -> {w.x + w.w / 2, w.y + w.h / 2} end
      assert {_, [{:header, :good}]} = click(state, middle.(good))
      assert {_, [{:header, :run}]} = click(state, middle.(run))
      # One that cannot be done now does nothing.
      assert {_, []} = click(state, middle.(skip))
      for a <- actions, do: assert(a.label in texts(state))

      # Nor does it look like one that can: that one has a box, and it has none,
      # not even an outline, which in high contrast is louder than the box.
      boxed? = fn w ->
        Enum.any?(prims(Renderer.render(state)), fn prim ->
          with %{translate: {x, y}} <- prim.transforms, {_, _, _} <- prim.data do
            abs(x - w.x) < 1 and abs(y - w.y) < 1
          else
            _ -> false
          end
        end)
      end

      assert boxed?.(good)
      refute boxed?.(skip)
    end

    defp chooser(extra \\ %{}) do
      Map.merge(
        %{
          lines: [%{text: "a line", tone: :dim, id: nil}],
          close?: true,
          filter: %{placeholder: "filter…"},
          buttons: [],
          controls: [
            %{
              kind: :segmented,
              options: [
                %{id: :mine, label: "Uncommitted", active?: true, tooltip: "What is mine"},
                %{id: :all, label: "Branches", active?: false, tooltip: nil}
              ]
            },
            %{
              kind: :picker,
              id: :whose,
              caption: "From",
              label: "a-rather-long-branch-name-to-fit",
              tooltip: "Choose",
              beside: %{
                id: :swap,
                glyph: "⇅",
                tooltip: "Swap",
                active?: false,
                enabled?: false
              }
            }
          ],
          toggles: [%{id: :whole, label: "Show unmodified files", on?: true, tooltip: nil}]
        },
        extra
      )
    end

    test "what is chosen between and what is on or off fits in any width, and answers" do
      for width <- [160, 200, 360, 900] do
        frame = Frame.new(%{pin: {0, 0}, size: {width, 400}})
        state = pane(%{model([]) | header: chooser()}, %{frame: frame})
        widgets = State.header_widgets(state)

        for w <- widgets do
          assert w.x >= 0 and w.x + w.w <= width, "#{inspect(w.id)} at #{width}"
          assert w.y + w.h <= State.header_height(state)
        end

        for a <- widgets, b <- widgets, a.id < b.id do
          assert a.x + a.w <= b.x + 0.01 or b.x + b.w <= a.x + 0.01 or a.y + a.h <= b.y or
                   b.y + b.h <= a.y,
                 "#{inspect(a.id)} over #{inspect(b.id)} at #{width}"
        end

        at = fn id ->
          w = Enum.find(widgets, &(&1.id == id))
          {w.x + w.w / 2, w.y + w.h / 2}
        end

        for {part, id} <- [option: :mine, option: :all, picker: :whose, toggle: :whole],
            do: assert({_, [{:header, ^id}]} = click(state, at.({part, id})))

        # One that cannot be used now does nothing.
        assert {_, []} = click(state, at.({:button, :swap}))

        # No name that is chosen between is cut short, however narrow.
        assert "Uncommitted" in texts(state)
        assert "Branches" in texts(state)
        assert "From" in texts(state)
      end
    end

    test "a control that lacks a key is refused at once" do
      assert_raise FunctionClauseError, fn ->
        pane(%{model([]) | header: chooser(%{controls: [%{kind: :picker, id: :x}]})})
      end
    end

    test "nothing in the header overlaps, in a narrow pane or a wide one" do
      for width <- [160, 300, 900] do
        frame = Frame.new(%{pin: {0, 0}, size: {width, 400}})
        widgets = State.header_widgets(pane(model([]), %{frame: frame}))

        for a <- widgets, b <- widgets, a.id < b.id do
          assert a.x + a.w <= b.x or b.x + b.w <= a.x or a.y + a.h <= b.y or b.y + b.h <= a.y,
                 "#{inspect(a.id)} over #{inspect(b.id)} at #{width}"
        end
      end
    end

    test "the wheel scrolls, stops at the ends, and lights the row that arrives" do
      state = pane(model(rows(1..100)))
      point = at_label(state, 0)
      down = Reducer.wheel(state, -1, point)
      assert down.scroll.offset_y == 40
      assert down.hovered == {:row, 2, nil}
      assert Reducer.wheel(down, 50, point).scroll.offset_y == 0

      max = 100 * 20 - State.body_frame(state).size.height
      assert_in_delta Reducer.wheel(state, -500, point).scroll.offset_y, max, 0.01
    end
  end

  describe "the keyboard" do
    test "up and down stop at the ends and keep the cursor in view" do
      state = pane(model(rows(1..100)))
      assert press(state, [:key_down]).cursor == 0
      assert press(state, [:key_down, :key_up, :key_up]).cursor == 0

      far = press(state, List.duplicate(:key_down, 60))
      assert far.cursor == 59
      top = far.scroll.offset_y
      assert 59 * 20 >= top and 60 * 20 <= top + State.body_frame(far).size.height + 0.01

      last = press(far, [:key_end, :key_down])
      assert last.cursor == 99
      assert press(last, [:key_home]).scroll.offset_y == 0
    end

    test "a page is a screenful less one row" do
      state = press(pane(model(rows(1..100))), [:key_home, :key_pagedown])
      on_screen = trunc(State.body_frame(state).size.height / 20)
      assert state.cursor == on_screen - 1
      assert press(state, [:key_pageup, :key_pageup]).cursor == 0
      assert press(state, List.duplicate(:key_pagedown, 20)).cursor == 99
    end

    test "Enter activates, Space previews, and either toggles a branch" do
      state = %{pane(model(tree())) | cursor: 1}
      assert {_, [{:activate, :a}]} = key(state, :key_enter)
      assert {_, [{:activate, :a}]} = key(state, :key_kpenter)
      assert {_, [{:preview, :a}]} = key(state, :key_space)
      assert {_, [{:toggle, :lib}]} = key(%{state | cursor: 0}, :key_enter)
      assert {_, [{:toggle, :lib}]} = key(%{state | cursor: 0}, :key_space)
      assert {_, [{:escape}]} = key(state, :key_esc)
    end

    test "Right opens a branch and then enters it; Left shuts it and then leaves" do
      state = pane(model(tree()))
      on = &%{state | cursor: &1}

      assert {_, [{:toggle, :sub}]} = key(on.(2), :key_right)
      assert {%{cursor: 1}, []} = key(on.(0), :key_right)
      assert {%{cursor: 1}, []} = key(on.(1), :key_right)
      assert {_, [{:toggle, :lib}]} = key(on.(0), :key_left)
      assert {%{cursor: 0}, []} = key(on.(1), :key_left)
      assert {%{cursor: 0}, []} = key(on.(2), :key_left)
      assert {%{cursor: 3}, []} = key(on.(4), :key_left)
      assert {%{cursor: 5}, []} = key(on.(5), :key_left)
    end

    test "no key does anything to a pane with no rows, or before there is a cursor" do
      keys = [:key_up, :key_down, :key_pageup, :key_pagedown, :key_home, :key_end]
      keys = keys ++ [:key_enter, :key_space, :key_left, :key_right, :key_f5]
      empty = pane(model([]))
      for key <- keys, do: assert({^empty, []} = key(empty, key))

      state = pane(model(rows(1..3)))
      for key <- [:key_enter, :key_space, :key_left], do: assert({^state, []} = key(state, key))
    end
  end

  describe "a new model" do
    test "scrolls to the selected row when it changes, and not otherwise" do
      state = pane(model(rows(1..500)))
      state = State.put_model(state, model(rows(1..500), %{selected_id: 300}))
      assert state.cursor == 299
      offset = state.scroll.offset_y
      assert offset > 0 and offset <= 299 * 20

      away = %{state | scroll: %{state.scroll | offset_y: 0}}
      again = State.put_model(away, model(rows(1..501), %{selected_id: 300}))
      assert again.scroll.offset_y == 0

      assert State.select(again, 400).scroll.offset_y > 0
      assert State.select(again, nil).scroll.offset_y == 0
    end

    test "a row selected before it arrives is scrolled to when it does" do
      state = pane(model(rows(1..10), %{selected_id: 200}))
      assert {state.cursor, state.scroll.offset_y} == {nil, 0}
      state = State.put_model(state, model(rows(1..500), %{selected_id: 200}))
      assert state.cursor == 199
      assert state.scroll.offset_y > 0
    end

    test "the cursor keeps its row, or its place when the row is gone" do
      state = %{pane(model(rows(1..10))) | cursor: 5}
      assert State.put_model(state, model(rows(4..10))).cursor == 2
      assert State.put_model(state, model(rows(1..5))).cursor == 4
      assert State.put_model(state, model([])).cursor == nil
    end

    test "after typing in the filter the cursor waits on the first match, at the top" do
      state = %{pane(model(rows(1..500))) | keys: :filter}
      state = State.put_cursor(state, 300)
      assert {typed, [{:filter_changed, "x"}]} = Reducer.filter(state, "x")
      assert {^typed, []} = Reducer.filter(typed, "x")
      assert typed.scroll.offset_y == 0
      found = State.put_model(typed, model(rows(200..400)))
      assert {_, [{:activate, 200}]} = key(found, :key_enter)
    end

    test "the first match is one that can be opened, not the heading it is under" do
      found = model([row(:section, %{kind: :branch, expanded?: true}), row(:hit, %{depth: 1})])
      found = %{found | selected_id: :hit}

      # Of two letters the second finds the same: nothing is selected anew.
      state =
        for text <- ["h", "hi"], reduce: %{pane(model(rows(1..9))) | keys: :filter} do
          state -> state |> Reducer.filter(text) |> elem(0) |> State.put_model(found)
        end

      assert {_, [{:activate, :hit}]} = key(state, :key_enter)
      # With headings only, it is the first of them.
      shut = model([row(:section, %{kind: :branch, expanded?: false})])
      state = state |> Reducer.filter("x") |> elem(0) |> State.put_model(shut)
      assert {_, [{:toggle, :section}]} = key(state, :key_enter)
    end

    test "a shorter list pulls the scroll back" do
      state = pane(model(rows(1..500)))
      state = %{state | scroll: %{state.scroll | offset_y: 5_000}}
      assert State.put_model(state, model(rows(1..3))).scroll.offset_y == 0
    end
  end

  # What a partial redraw leaves on the screen is what a full one draws.
  test "every partial redraw equals a full one" do
    :rand.seed(:exsss, {1, 2, 3})
    actions = [%{id: :go, glyph: "g", tooltip: "Go"}]

    lists = [
      Enum.map(1..300, &row(&1, %{actions: actions, check: rem(&1, 2) == 0})),
      Enum.map(50..90, &row(&1, %{actions: actions})),
      tree(),
      []
    ]

    empty = %{text: "Nothing", action: %{id: :clear, label: "Clear"}}
    first = pane(model(hd(lists), %{empty: empty}), %{focused: true})

    Enum.reduce(1..300, {first, Renderer.render(first)}, fn step, {old, graph} ->
      point = {:rand.uniform(300), :rand.uniform(500)}
      n = :rand.uniform(10)

      new =
        case n do
          1 ->
            State.put_model(old, model(Enum.random(lists), %{empty: empty}))

          2 ->
            State.put_model(
              old,
              model(Tuple.to_list(old.rows), %{empty: empty, busy?: not old.busy?})
            )

          3 ->
            State.select(old, Enum.random([nil, :a, 60, 200]))

          4 ->
            State.put_theme(old, %{row_height: Enum.random([20, 26])})

          5 ->
            %{old | focused: not old.focused}

          6 ->
            elem(Reducer.key(old, Enum.random([:key_down, :key_up, :key_end, :key_pageup])), 0)

          n when n in 7..8 ->
            Reducer.hover(old, point)

          _ ->
            Reducer.wheel(old, Enum.random([-3, -1, 1]), point)
        end

      graph = Renderer.update(graph, old, new)
      assert drawn(graph) == drawn(Renderer.render(new)), "step #{step}, change #{n}"
      {new, graph}
    end)
  end

  # Rows and pieces are put back last, so siblings are compared as a set. The
  # field is told of its settings by message.
  defp drawn(graph), do: drawn(graph, 0)

  defp drawn(graph, uid) do
    case graph.primitives[uid] do
      %{module: Scenic.Primitive.Group, data: children} = p ->
        {p.id, p.styles, p.transforms, children |> Enum.map(&drawn(graph, &1)) |> Enum.sort()}

      %{module: Scenic.Primitive.Component} = p ->
        {p.id, p.transforms}

      p ->
        {p.id, p.module, p.data, p.styles, p.transforms}
    end
  end
end
