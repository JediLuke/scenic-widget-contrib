defmodule ScenicWidgets.SideNav.KeyboardFocusTest do
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.SideNav.{Item, Reducer, Renderizer, State}
  alias Widgex.Frame

  # Down / Up move the keyboard focus. The ring that shows it has to move with
  # it, or Enter, F2 and Delete act on a row the user cannot see (B-145).
  defp tree do
    for index <- 1..5 do
      %Item{id: "file-#{index}", title: "file-#{index}", type: :page}
    end
  end

  defp rings(graph) do
    for {_uid, %{module: Scenic.Primitive.Group, id: id, data: kids}} <- graph.primitives,
        is_atom(id),
        id = Atom.to_string(id),
        String.starts_with?(id, "row_"),
        Enum.any?(kids, fn uid ->
          child = graph.primitives[uid]

          # Scenic normalises the colour, so the ring is told apart by its
          # 2 px stroke (the rename box has 1 px, the drop outline 3 px).
          child.module == Scenic.Primitive.Rectangle and
            match?({2, _}, Map.get(child.styles, :stroke))
        end),
        do: id
  end

  test "the focus ring follows Down and Up" do
    state =
      State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 400}), tree: tree()})
      |> State.set_focused("file-1")
      # The tree has the keyboard: the ring is drawn only then (QA B-220).
      |> Map.put(:focused, true)

    graph = Renderizer.initial_render(Graph.build(), state)
    assert rings(graph) == ["row_file-1"]

    down = Reducer.handle_key_down(state)
    assert down.focused_id == "file-2"
    graph = Renderizer.update_render(graph, state, down)
    assert rings(graph) == ["row_file-2"]

    up = Reducer.handle_key_up(down)
    graph = Renderizer.update_render(graph, down, up)
    assert rings(graph) == ["row_file-1"]
  end

  test "the ring moves when one step both scrolls and moves focus" do
    state =
      State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 60}), tree: tree()})
      |> State.set_focused("file-2")
      # The tree has the keyboard: the ring is drawn only then (QA B-220).
      |> Map.put(:focused, true)

    graph = Renderizer.initial_render(Graph.build(), state)
    down = Reducer.handle_key_down(state)

    assert down.scroll.offset_y != state.scroll.offset_y
    graph = Renderizer.update_render(graph, state, down)
    assert rings(graph) == ["row_file-3"]
  end

  test "Down scrolls vertically only, even into a nested row in a narrow pane" do
    # A row's bounds are wider than a 250 px pane, so scrolling to show the
    # whole row used to push the tree sideways on every Down into a folder.
    wide = %Item{id: "wide", title: String.duplicate("wide ", 20), type: :page}
    dir = %Item{id: "dir", title: "dir", type: :group, children: tree()}

    state =
      State.new(%{
        frame: Frame.new(pin: {0, 0}, size: {250, 400}),
        tree: [dir, wide],
        expanded: MapSet.new(["dir"])
      })
      |> State.set_focused("dir")

    assert state.scroll.content_width > state.scroll.viewport_width

    down = Reducer.handle_key_down(state)
    assert down.focused_id == "file-1"
    assert down.scroll.offset_x == 0

    down2 = Reducer.handle_key_down(down)
    assert down2.focused_id == "file-2"
    assert down2.scroll.offset_x == 0
  end

  test "End on a tree that overflows both ways shows the last row above the scrollbar" do
    # The horizontal scrollbar is drawn over the bottom of the view. The tree
    # reserves room for it at the end of its content, but auto-scroll stopped
    # 4 px past the row, leaving it half under the bar (B-146).
    wide = %Item{id: "wide", title: String.duplicate("wide ", 20), type: :page}
    files = for index <- 1..20, do: %Item{id: "f-#{index}", title: "f-#{index}", type: :page}

    state =
      State.new(%{frame: Frame.new(pin: {0, 0}, size: {250, 200}), tree: [wide | files]})
      |> State.set_focused("wide")

    assert state.scroll.content_width > state.scroll.viewport_width

    last = Reducer.handle_key_end(state)
    assert last.focused_id == "f-20"
    assert last.scroll.offset_y == Widgex.Scroll.ScrollState.max_offset_y(last.scroll)
  end

  test "PageDown and PageUp move the focus a page and keep it in view" do
    # Home and End were bound, the page keys were not: they did nothing (B-147).
    # 140 px of 28 px rows is 5 rows; a page keeps one of them, so it is 4.
    files = for index <- 1..20, do: %Item{id: "f-#{index}", title: "f-#{index}", type: :page}

    state =
      State.new(%{frame: Frame.new(pin: {0, 0}, size: {250, 140}), tree: files})
      |> State.set_focused("f-1")

    down = Reducer.handle_key_page_down(state)
    assert down.focused_id == "f-5"

    down = down |> Reducer.handle_key_page_down() |> Reducer.handle_key_page_down()
    assert down.focused_id == "f-13"
    assert down.scroll.offset_y > 0

    assert Reducer.handle_key_page_down(%{down | focused_id: "f-18"}).focused_id == "f-20"

    up = Reducer.handle_key_page_up(down)
    assert up.focused_id == "f-9"
    assert Reducer.handle_key_page_up(up).focused_id == "f-5"
    top = up |> Reducer.handle_key_page_up() |> Reducer.handle_key_page_up()
    assert top.focused_id == "f-1"
    assert top.scroll.offset_y == 0
  end

  test "Shift+Down and Shift+Up extend the selection from the clicked row" do
    # Shift+click range-selects, Shift+arrows moved the focus only (B-148).
    state =
      State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 400}), tree: tree()})
      |> State.select("file-2")

    down = state |> Reducer.handle_key_down([:shift]) |> Reducer.handle_key_down([:shift])
    assert down.focused_id == "file-4"
    assert MapSet.equal?(down.selected_ids, MapSet.new(["file-2", "file-3", "file-4"]))

    up =
      down
      |> Reducer.handle_key_up([:shift])
      |> Reducer.handle_key_up([:shift])
      |> Reducer.handle_key_up([:shift])

    assert up.focused_id == "file-1"
    assert MapSet.equal?(up.selected_ids, MapSet.new(["file-1", "file-2"]))

    # A plain arrow moves the focus only, as before.
    assert Reducer.handle_key_down(up, []).selected_ids == up.selected_ids
  end
end
