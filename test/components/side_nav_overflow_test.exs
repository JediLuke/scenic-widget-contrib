defmodule ScenicWidgets.SideNav.OverflowTest do
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.SideNav.{Item, Reducer, Renderizer, State}
  alias Widgex.Frame
  alias Widgex.Scroll.ScrollState

  @long "Ünïcödé — and a long title that runs well past the width of any sidebar"

  # Merlinex's sidebar: 220 px wide, the tidbits one level down under an
  # open "All" group, one title far wider than the frame.
  defp state(opts \\ %{}) do
    items =
      for i <- 1..40 do
        %Item{id: "t#{i}", title: if(i == 3, do: @long, else: "tidbit #{i}"), type: :page}
      end

    tree = [%Item{id: "all", title: "All", type: :folder, children: items}]

    %{frame: Frame.new(pin: {0, 0}, size: {220, 600}), tree: tree, expanded: MapSet.new(["all"])}
    |> Map.merge(opts)
    |> State.new()
  end

  defp drawn_title(state, id) do
    graph = Renderizer.initial_render(Graph.build(), state)
    [primitive] = Graph.get(graph, String.to_atom("item_text_#{id}"))
    primitive.data
  end

  test "Down keeps the list where it is sideways (M-92: it slid 64 px left)" do
    state = %{state() | focused_id: "t1"}

    state = Reducer.handle_key_down(state)
    state = Reducer.handle_key_down(state)

    assert state.focused_id == "t3"
    assert state.scroll.offset_x == 0
  end

  test "the default keeps the sideways range a file tree needs (Quillex)" do
    state = state()

    assert state.overflow_x == :scroll
    assert ScrollState.max_offset_x(state.scroll) > 0
    assert drawn_title(state, "t3") == @long
  end

  test "overflow_x: :truncate leaves no sideways range for a wheel to move into (M-104)" do
    state = state(%{overflow_x: :truncate})

    assert ScrollState.max_offset_x(state.scroll) == 0
    assert {:noop, _} = Reducer.handle_scroll_input(state, {-200, 0})
  end

  test "overflow_x: :truncate cuts a long title with an ellipsis and leaves short ones whole" do
    state = state(%{overflow_x: :truncate})

    assert String.ends_with?(drawn_title(state, "t3"), "...")
    assert String.length(drawn_title(state, "t3")) < String.length(@long)
    assert drawn_title(state, "t1") == "tidbit 1"
  end

  test "a cut row keeps its suffix whole: only the name before it is cut (Merlinex M-230)" do
    long = String.duplicate("W", 20) <> " (1)"
    short = "Bake (0)"

    tree = [
      %Item{id: "all", title: "All", type: :folder, children: [
        %Item{id: "long", title: long, type: :page, suffix: " (1)"},
        %Item{id: "short", title: short, type: :page, suffix: " (0)"},
        %Item{id: "plain", title: long, type: :page}
      ]}
    ]

    state =
      %{frame: Frame.new(pin: {0, 0}, size: {220, 600}), tree: tree, expanded: MapSet.new(["all"]), overflow_x: :truncate}
      |> State.new()

    assert String.ends_with?(drawn_title(state, "long"), "... (1)")
    assert String.starts_with?(drawn_title(state, "long"), "WWW")
    assert drawn_title(state, "short") == short
    # Without a suffix the whole title is cut, count and all, as before.
    refute String.ends_with?(drawn_title(state, "plain"), "(1)")
  end

  test "cut: :middle keeps both ends of a cut title, so two titles that start alike read differently (Merlinex M-702 item 7)" do
    one = "project-garden-shed-2026-phase-of-the-foundation-and-footings-part-ONE"
    two = "project-garden-shed-2026-phase-of-the-foundation-and-footings-part-TWO"

    tree = [
      %Item{id: "all", title: "All", type: :folder, children: [
        %Item{id: "one", title: one <> " (3)", type: :page, suffix: " (3)"},
        %Item{id: "two", title: two, type: :page},
        %Item{id: "short", title: "Bake (0)", type: :page, suffix: " (0)"}
      ]}
    ]

    data = %{frame: Frame.new(pin: {0, 0}, size: {220, 600}), tree: tree, expanded: MapSet.new(["all"]), overflow_x: :truncate}

    middle = State.new(Map.put(data, :cut, :middle))
    assert drawn_title(middle, "one") =~ ~r/^project.*\.\.\..*part-ONE \(3\)$/
    assert drawn_title(middle, "two") =~ ~r/^project.*\.\.\..*part-TWO$/
    assert drawn_title(middle, "short") == "Bake (0)"

    # The default still cuts at the end: both rows read alike.
    plain = State.new(data)
    assert String.ends_with?(drawn_title(plain, "one"), "... (3)")
    assert String.ends_with?(drawn_title(plain, "two"), "...")
  end

  test "overflow_x survives an expand that re-measures the content" do
    tree = [%Item{id: "all", title: "All", type: :folder, children: [%Item{id: "x", title: @long, type: :page}]}]

    state =
      %{frame: Frame.new(pin: {0, 0}, size: {220, 600}), tree: tree, overflow_x: :truncate}
      |> State.new()
      |> State.toggle_expanded("all")

    assert ScrollState.max_offset_x(state.scroll) == 0
  end
end
