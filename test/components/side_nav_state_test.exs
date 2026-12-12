defmodule ScenicWidgets.SideNav.StateTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.SideNav.{Api, Item, Reducer, State}
  alias Widgex.Frame

  test "reserves bottom clearance only when horizontal scrolling is present" do
    item = %Item{id: "wide", title: String.duplicate("wide ", 20), type: :page}

    narrow_state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {100, 100}), tree: [item]})
    wide_state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {1_000, 100}), tree: [item]})

    assert narrow_state.scroll.content_width > narrow_state.scroll.viewport_width
    assert narrow_state.scroll.content_height == 48

    assert wide_state.scroll.content_width <= wide_state.scroll.viewport_width
    assert wide_state.scroll.content_height == 28
  end

  test "shows scrollbars as soon as expansion makes the tree overflow" do
    children =
      for index <- 1..10 do
        %Item{id: "file-#{index}", title: "file-#{index}", type: :page}
      end

    directory = %Item{id: "dir", title: "dir", type: :group, children: children}
    state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 100}), tree: [directory]})

    refute state.scroll.scrollbar_visible
    assert state.scroll.scrollbar_opacity == 0

    expanded = State.toggle_expanded(state, "dir")

    assert expanded.scroll.content_height > expanded.scroll.viewport_height
    assert expanded.scroll.scrollbar_visible
    assert expanded.scroll.scrollbar_opacity == 255
  end

  test "collapsed descendants do not create phantom horizontal overflow" do
    long_child = %Item{
      id: "long-child",
      title: String.duplicate("very-long-name-", 8),
      type: :page
    }

    directory = %Item{id: "dir", title: "dir", type: :group, children: [long_child]}
    state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {250, 120}), tree: [directory]})

    assert state.scroll.content_width <= state.scroll.viewport_width
    assert state.scroll.content_height == 28

    expanded = State.toggle_expanded(state, "dir")

    assert expanded.scroll.content_width > expanded.scroll.viewport_width
    assert expanded.scroll.content_height == 76
  end

  test "vertical scrollbar adds end clearance to an existing horizontal overflow" do
    long_title = String.duplicate("wide-", 12)
    wide_item = %Item{id: "wide", title: long_title, type: :page}
    frame = Frame.new(pin: {0, 0}, size: {200, 100})

    horizontal_only = State.new(%{frame: frame, tree: [wide_item]})

    both_axes =
      State.new(%{
        frame: frame,
        tree: [wide_item | for(index <- 1..8, do: %Item{id: index, title: "short", type: :page})]
      })

    assert horizontal_only.scroll.content_width > horizontal_only.scroll.viewport_width
    assert horizontal_only.scroll.content_height <= horizontal_only.scroll.viewport_height
    assert both_axes.scroll.content_height > both_axes.scroll.viewport_height
    assert both_axes.scroll.content_width == horizontal_only.scroll.content_width + 16
  end

  test "plain, ctrl, and shift selection remain separate from the active item" do
    tree =
      for index <- 1..5 do
        %Item{id: "file-#{index}", title: "file-#{index}", type: :page}
      end

    state =
      State.new(%{
        frame: Frame.new(pin: {0, 0}, size: {200, 200}),
        tree: tree,
        active_id: "file-5"
      })

    one = State.select(state, "file-1")
    assert one.selected_ids == MapSet.new(["file-1"])
    assert one.active_id == "file-5"

    toggled = State.select(one, "file-3", [:ctrl])
    assert toggled.selected_ids == MapSet.new(["file-1", "file-3"])

    untoggled = State.select(toggled, "file-3", [:ctrl])
    assert untoggled.selected_ids == MapSet.new(["file-1"])

    anchored = State.select(one, "file-2")
    ranged = State.select(anchored, "file-4", [:shift])
    assert ranged.selected_ids == MapSet.new(["file-2", "file-3", "file-4"])
    assert ranged.active_id == "file-5"
  end

  test "driver-specific control and shift modifier names build visible selection" do
    tree =
      for index <- 1..4 do
        %Item{id: "file-#{index}", title: "file-#{index}", type: :page}
      end

    state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 200}), tree: tree})
    state = State.select(state, "file-1")
    state = State.select(state, "file-3", [:key_left_control])
    assert state.selected_ids == MapSet.new(["file-1", "file-3"])

    state = State.select(state, "file-4", [:key_left_shift])
    assert state.selected_ids == MapSet.new(["file-3", "file-4"])
  end

  test "tree refresh remaps expanded and selected paths after a directory move" do
    old_root = "/project/source"
    destination = "/project/target/source"
    old_child = Path.join(old_root, "child.txt")
    new_child = Path.join(destination, "child.txt")

    old_tree = [
      %Item{
        id: old_root,
        title: "source",
        type: :group,
        children: [%Item{id: old_child, title: "child.txt", type: :page}]
      }
    ]

    state =
      State.new(%{frame: Frame.new(pin: {0, 0}, size: {250, 200}), tree: old_tree})
      |> State.toggle_expanded(old_root)
      |> State.select(old_child)

    state = %{state | pending_path_moves: [{old_root, destination}]}

    new_tree = [
      %Item{
        id: destination,
        title: "source",
        type: :group,
        children: [%Item{id: new_child, title: "child.txt", type: :page}]
      }
    ]

    refreshed = ScenicWidgets.SideNav.Api.update_tree(state, new_tree)
    assert MapSet.member?(refreshed.expanded, destination)
    assert refreshed.selected_ids == MapSet.new([new_child])
    assert refreshed.selection_anchor == new_child
    assert refreshed.pending_path_moves == []
  end

  test "active id may arrive before a refreshed tree contains it" do
    state =
      State.new(%{
        frame: Frame.new(pin: {0, 0}, size: {200, 200}),
        tree: [%Item{id: "old.txt", title: "old.txt", type: :page}]
      })

    updated = State.set_active(state, "renamed.txt")

    assert updated.active_id == "renamed.txt"
    assert updated.expanded == state.expanded
  end

  test "a host's new props keep the user's scroll and open folders" do
    rows = fn n -> for i <- 1..n, do: %Item{id: "row-#{i}", title: "row #{i}", type: :page} end
    tree = fn n -> [%Item{id: "all", title: "All", type: :group, children: rows.(n)}] end
    frame = Frame.new(pin: {0, 0}, size: {200, 300})

    state =
      State.new(%{frame: frame, tree: tree.(100)})
      |> State.toggle_expanded("all")

    scrolled = %{state | scroll: %{state.scroll | offset_y: 1_200}}

    updated =
      ScenicWidgets.SideNav.Api.take_update(scrolled, %{
        frame: frame,
        tree: tree.(101),
        active_id: "row-50"
      })

    assert updated.scroll.offset_y == 1_200
    assert MapSet.member?(updated.expanded, "all")
    assert updated.active_id == "row-50"
    assert updated.scroll.content_height > scrolled.scroll.content_height
  end

  test "a host's new frame resizes the navigator and keeps its scroll, clamped" do
    rows = for i <- 1..100, do: %Item{id: "row-#{i}", title: "row #{i}", type: :page}
    tree = [%Item{id: "all", title: "All", type: :group, children: rows}]
    tall = Frame.new(pin: {0, 0}, size: {200, 1_300})
    short = Frame.new(pin: {0, 0}, size: {200, 800})

    state =
      State.new(%{frame: tall, tree: tree})
      |> State.toggle_expanded("all")

    scrolled = %{state | scroll: %{state.scroll | offset_y: 300}}

    shorter = ScenicWidgets.SideNav.Api.take_update(scrolled, %{frame: short, tree: tree})

    assert shorter.frame == short
    assert shorter.scroll.viewport_height == 800
    assert shorter.scroll.offset_y == 300
    assert MapSet.member?(shorter.expanded, "all")

    # Scrolled to the bottom of a short frame, a taller one clamps the offset.
    bottom = %{shorter | scroll: %{shorter.scroll | offset_y: Widgex.Scroll.ScrollState.max_offset_y(shorter.scroll)}}
    taller = ScenicWidgets.SideNav.Api.take_update(bottom, %{frame: tall, tree: tree})

    assert taller.scroll.viewport_height == 1_300
    assert taller.scroll.offset_y == Widgex.Scroll.ScrollState.max_offset_y(taller.scroll)
    assert taller.scroll.offset_y < bottom.scroll.offset_y
  end

  defp a_group(focused_id) do
    children = [%Item{id: "child", title: "child", type: :page}]
    group = %Item{id: "grp", title: "grp", type: :group, children: children}

    %{frame: Frame.new(pin: {0, 0}, size: {200, 200}), tree: [group]}
    |> State.new()
    |> State.set_focused(focused_id)
  end

  test "Left on an unfolded group folds it and owes the host a :collapse (M-245)" do
    open = a_group("grp") |> State.expand("grp")
    folded = Reducer.handle_key_left(open)

    refute MapSet.member?(folded.expanded, "grp")
    assert Reducer.expansion_events(open, folded) == [{:sidebar, :collapse, "grp"}]
  end

  test "Right on a folded group unfolds it and owes the host an :expand (M-245)" do
    shut = a_group("grp")
    unfolded = Reducer.handle_key_right(shut)

    assert MapSet.member?(unfolded.expanded, "grp")
    assert Reducer.expansion_events(shut, unfolded) == [{:sidebar, :expand, "grp"}]
  end

  test "a key that only moves the focus owes the host nothing (M-245)" do
    open = a_group("grp") |> State.expand("grp")

    # Right on an unfolded group moves into it; Left on the child moves back up.
    into = Reducer.handle_key_right(open)
    assert into.focused_id == "child"
    assert Reducer.expansion_events(open, into) == []

    back = Reducer.handle_key_left(into)
    assert back.focused_id == "grp"
    assert Reducer.expansion_events(into, back) == []
    assert Reducer.expansion_events(open, Reducer.handle_key_down(open)) == []
  end

  defp five_rows(active_id) do
    tree =
      for index <- 1..5 do
        %Item{id: "file-#{index}", title: "file-#{index}", type: :page}
      end

    State.new(%{
      frame: Frame.new(pin: {0, 0}, size: {200, 200}),
      tree: tree,
      active_id: active_id
    })
  end

  test "a host's deselect takes only the named rows out of the selection" do
    several = five_rows("file-1") |> State.select("file-2") |> State.select("file-3", [:ctrl])

    left = Api.deselect(several, ["file-2", "file-5"])
    assert left.selected_ids == MapSet.new(["file-3"])
    # The active row and the keyboard focus are not the selection's to move.
    assert left.active_id == "file-1"
    assert left.focused_id == several.focused_id

    assert Api.deselect(left, ["file-3"]).selected_ids == MapSet.new()
    assert Api.deselect(several, []) == several
  end

  test "a host moving the active row takes a one-row selection with it" do
    clicked = five_rows("file-1") |> State.select("file-1")

    moved = Api.set_active(clicked, "file-4")
    assert moved.active_id == "file-4"
    assert moved.selected_ids == MapSet.new(["file-4"])
    assert moved.selection_anchor == "file-4"
    assert moved.focused_id == "file-4"

    # The same active id again (a host's re-render) leaves the selection alone.
    folder = State.select(moved, "file-2")
    assert Api.set_active(folder, "file-4").selected_ids == MapSet.new(["file-2"])

    # Focus elsewhere (a keyboard move) stays where it is.
    elsewhere = State.set_focused(clicked, "file-5")
    assert Api.set_active(elsewhere, "file-4").focused_id == "file-5"

    # Several rows are the user's operation set: they stay.
    several = State.select(folder, "file-3", [:ctrl])
    kept = Api.set_active(several, "file-5")
    assert kept.active_id == "file-5"
    assert kept.selected_ids == MapSet.new(["file-2", "file-3"])
  end

  test "revealing the focus scrolls the ring's row into view and makes nothing current (Merlinex M-716)" do
    rows = for n <- 1..30, do: %Item{id: "file-#{n}", title: "file-#{n}", type: :page}
    tree = [%Item{id: "dir", title: "dir", type: :group, children: rows}]
    state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {120, 200}), tree: tree, active_id: "dir"})
    state = State.toggle_expanded(state, "dir")
    %{y: y, height: height} = state.item_bounds["file-28"]

    # The current row out of view below, no keyboard row: the current row shows.
    current = Api.set_active(state, "file-28")
    assert current.scroll.offset_y == 0
    shown = Api.reveal_focus(current)
    assert shown.scroll.offset_y >= y + height - 200
    assert shown.scroll.offset_y <= y
    assert shown.scroll.offset_x == 0
    assert shown.active_id == "file-28"
    assert shown.selected_ids == current.selected_ids

    # The keyboard's row wins over the current one, and stays the keyboard's.
    keyed = State.set_focused(shown, "file-1")
    back = Api.reveal_focus(keyed)
    assert back.scroll.offset_y <= state.item_bounds["file-1"].y
    assert back.focused_id == "file-1"
    assert back.active_id == "file-28"

    # A row already in view scrolls nothing.
    assert Api.reveal_focus(back).scroll == back.scroll

    # Nothing to show: nothing moves.
    assert Api.reveal_focus(%{state | active_id: nil}).scroll == state.scroll
  end

  test "a host revealing a row out of view makes it current and scrolls it into view (Merlinex M-463)" do
    rows = for n <- 1..30, do: %Item{id: "file-#{n}", title: "file-#{n}", type: :page}
    tree = [%Item{id: "dir", title: "dir", type: :group, children: rows}]
    state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {120, 200}), tree: tree, active_id: "dir"})
    state = State.toggle_expanded(state, "dir")
    assert state.scroll.offset_y == 0

    %{y: y, height: height} = state.item_bounds["file-28"]
    assert y + height > 200

    revealed = Api.reveal(state, "file-28")
    assert revealed.active_id == "file-28"
    assert revealed.scroll.offset_y >= y + height - 200
    assert revealed.scroll.offset_y <= y
    # Vertical only: the row's fixed width never scrolls a narrow frame sideways.
    assert revealed.scroll.offset_x == 0

    # A row already in view scrolls nothing.
    back = Api.reveal(%{revealed | scroll: state.scroll}, "file-2")
    assert back.scroll.offset_y == 0

    # A row its tree does not hold yet is made current, unscrolled.
    early = Api.reveal(state, "not-yet")
    assert early.active_id == "not-yet"
    assert early.scroll.offset_y == 0

    # Inside a collapsed group: the group opens and the row is scrolled to.
    folded = State.toggle_expanded(state, "dir")
    assert Api.reveal(folded, "file-28").scroll.offset_y >= y + height - 200
  end

  test "a host making a row's group active leaves the selection on the row (Merlinex M-261)" do
    rows = for n <- 1..3, do: %Item{id: "file-#{n}", title: "file-#{n}", type: :page}

    tree = [
      %Item{id: "dir", title: "dir", type: :group, children: rows},
      %Item{id: "top", title: "top", type: :page}
    ]

    frame = Frame.new(pin: {0, 0}, size: {200, 400})
    state = State.new(%{frame: frame, tree: tree, active_id: "top"})

    # The user clicks file-2 while "top" is active; the host then makes
    # file-2's group current, by its props and by a put.
    clicked = State.select(state, "file-2")
    rerendered = Api.take_update(clicked, %{frame: frame, tree: tree, active_id: "dir"})
    assert rerendered.active_id == "dir"
    assert rerendered.selected_ids == MapSet.new(["file-2"])

    put = Api.set_active(clicked, "dir")
    assert put.active_id == "dir"
    assert put.selected_ids == MapSet.new(["file-2"])
    assert put.focused_id == "file-2"

    # A row outside the new active row still gives the selection up.
    top = Api.set_active(put, "top")
    assert top.selected_ids == MapSet.new(["top"])
  end

  test "a host's re-render moving the active row leaves the keyboard focus where it was" do
    tree =
      for index <- 1..5 do
        %Item{id: "file-#{index}", title: "file-#{index}", type: :page}
      end

    frame = Frame.new(pin: {0, 0}, size: {200, 200})
    # The user pressed Enter on file-3 (selected, active, focused); the host
    # then re-renders with its own current row, file-1.
    {:navigate, "file-3", entered} =
      five_rows("file-1") |> State.set_focused("file-3") |> Reducer.handle_key_enter()

    rerendered = Api.take_update(entered, %{frame: frame, tree: tree, active_id: "file-1"})
    assert rerendered.active_id == "file-1"
    assert rerendered.selected_ids == MapSet.new(["file-1"])
    assert rerendered.focused_id == "file-3"

    # Down then carries on from file-3.
    assert Reducer.handle_key_down(rerendered).focused_id == "file-4"
  end

  test "Enter on a focused row makes it the selection as well as the active row" do
    clicked = five_rows("file-1") |> State.select("file-1")
    focused = State.set_focused(clicked, "file-3")

    assert {:navigate, "file-3", entered} = Reducer.handle_key_enter(focused)
    assert entered.active_id == "file-3"
    assert entered.selected_ids == MapSet.new(["file-3"])
  end

  test "Enter on a group row selects it and leaves the active row where the host put it, as its click does" do
    rows = for n <- 1..3, do: %Item{id: "file-#{n}", title: "file-#{n}", type: :page}
    tree = [%Item{id: "dir", title: "dir", type: :group, children: rows}, %Item{id: "top", title: "top", type: :page}]
    state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 400}), tree: tree, active_id: "top"})

    focused = state |> State.select("top") |> State.set_focused("dir")
    assert {:navigate, "dir", entered} = Reducer.handle_key_enter(focused)
    assert entered.active_id == "top"
    assert entered.selected_ids == MapSet.new(["dir"])
    assert entered.focused_id == "dir"

    # With no active row, none appears.
    bare = State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 400}), tree: tree}) |> State.set_focused("dir")
    assert {:navigate, "dir", %State{active_id: nil}} = Reducer.handle_key_enter(bare)

    # A leaf row still becomes the active row.
    assert {:navigate, "top", %State{active_id: "top"}} =
             Reducer.handle_key_enter(State.set_focused(bare, "top"))
  end

  # Merlinex M-222 / M-240: the pointer leaving a row is how the nav learns it
  # went off it (onto the host's river, a dialog, out of the window).
  test "the pointer leaving the hovered row clears the hover" do
    hovered = %{five_rows("file-1") | hovered_id: "file-2"}

    assert State.leave_row(hovered, "file-2").hovered_id == nil
  end

  test "a leave from a row the pointer already moved off keeps the hover on the row it moved onto" do
    # Scenic sends the leave after the :cursor_pos that put the hover on file-3.
    hovered = %{five_rows("file-1") | hovered_id: "file-3"}

    assert State.leave_row(hovered, "file-2") == hovered
    unhovered = %{hovered | hovered_id: nil}
    assert State.leave_row(unhovered, "file-2") == unhovered
  end

  test "a fetch hands the parent the SideNav's state, focus included (Merlinex M-260)" do
    state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 100}), tree: []})

    for focused <- [true, false] do
      scene = %Scenic.Scene{assigns: %{state: %{state | focused: focused}}}

      assert {:reply, {:ok, %State{focused: ^focused}}, ^scene} =
               ScenicWidgets.SideNav.handle_fetch(self(), scene)
    end
  end
end
