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

  test "cut: :middle cuts look-alike rows (alike at both ends, parting in the middle) around where they part, so each row says which one it is (Merlinex M-740, F-642)" do
    entry = fn n -> "Garden shed rebuild notes for spring twenty twenty seven, entry #{n} of the long series" end
    tag = fn n -> "project-garden-shed-2026-phase-#{n}-of-the-foundation-and-footings-notes" end

    entries =
      for n <- ~w(00451 00452 00453) do
        %Item{id: "e#{n}", title: entry.(n), type: :page}
      end

    tags =
      for n <- 1..2 do
        %Item{id: "tag#{n}", title: tag.(n) <> " (63)", type: :page, suffix: " (63)"}
      end

    lone = "A lone note whose long title runs well past the width of the sidebar"
    # Far below the drawn window: still a look-alike of the drawn entries
    filler = for i <- 1..60, do: %Item{id: "f#{i}", title: "tidbit #{i}", type: :page}
    far = %Item{id: "far", title: entry.("00999"), type: :page}

    tree = [
      %Item{id: "tags", title: "Tags", type: :folder, children: tags},
      %Item{id: "all", title: "All", type: :folder, children: entries ++ [%Item{id: "lone", title: lone, type: :page}] ++ filler ++ [far]}
    ]

    data = %{frame: Frame.new(pin: {0, 0}, size: {220, 600}), tree: tree, expanded: MapSet.new(["all", "tags"]),
             overflow_x: :truncate, cut: :middle}

    state = State.new(data)
    rows = for n <- ~w(00451 00452 00453), do: drawn_title(state, "e#{n}")
    assert length(Enum.uniq(rows)) == 3, "look-alike entries read the same: #{inspect(rows)}"
    for {row, n} <- Enum.zip(rows, ~w(00451 00452 00453)), do: assert(row =~ n)

    tag_rows = for n <- 1..2, do: drawn_title(state, "tag#{n}")
    assert length(Enum.uniq(tag_rows)) == 2, "look-alike tags read the same: #{inspect(tag_rows)}"
    for {row, n} <- Enum.zip(tag_rows, 1..2) do
      assert row =~ "phase-#{n}"
      assert String.ends_with?(row, " (63)")
    end

    # A row with no look-alike keeps both ends, as before
    assert drawn_title(state, "lone") =~ ~r/^A lone.*\.\.\..*sidebar$/
  end

  test "cut: :middle tells look-alikes apart when a name holds an ellipsis of its own in the start it keeps (Merlinex M-740)" do
    dots = fn n -> "Wait... a long title with dots early on, entry #{n} of the long series here" end
    rows = for n <- ~w(a b), do: %Item{id: "d#{n}", title: dots.(n), type: :page}
    tree = [%Item{id: "all", title: "All", type: :folder, children: rows}]

    data = %{frame: Frame.new(pin: {0, 0}, size: {220, 600}), tree: tree, expanded: MapSet.new(["all"]),
             overflow_x: :truncate, cut: :middle}

    state = State.new(data)
    drawn = for n <- ~w(a b), do: drawn_title(state, "d#{n}")
    assert length(Enum.uniq(drawn)) == 2, "look-alikes with a \"...\" of their own read the same: #{inspect(drawn)}"
    for {row, n} <- Enum.zip(drawn, ~w(a b)), do: assert(row =~ "entry #{n}")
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
