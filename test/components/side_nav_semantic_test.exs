defmodule ScenicWidgets.SideNav.SemanticTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.SideNav
  alias ScenicWidgets.SideNav.{Item, State}
  alias Widgex.Frame

  # Merlinex's sidebar: rows nested under one open group.
  defp state(count) do
    rows = for i <- 1..count, do: %Item{id: "t#{i}", title: "tidbit #{i}", type: :page}
    tree = [%Item{id: "all", title: "All", type: :folder, expanded: true, children: rows}]
    State.new(%{frame: Frame.new(pin: {0, 0}, size: {260, 600}), tree: tree})
  end

  defp by_id(entries), do: Map.new(entries, &{&1.id, &1})

  test "every row with bounds gets its text entry, and a row with children its chevron" do
    st = state(3)
    entries = by_id(SideNav.semantic_entries(st, {10, 20}))

    assert Map.keys(entries) |> Enum.sort() ==
             Enum.sort([:chevron_all, :item_text_all, :item_text_t1, :item_text_t2, :item_text_t3])

    t2 = entries[:item_text_t2]
    bounds = st.item_bounds["t2"]
    assert t2.label == "tidbit 2"
    assert t2.role == :link
    assert t2.screen_bounds.top == 20 + bounds.y
    assert t2.screen_bounds.left == 10 + t2.local_bounds.left
    assert entries[:chevron_all].label == "Chevron for All"
  end

  test "the entries cost grows with the row count, not with its square" do
    small = state(1_250)
    large = state(2_500)

    assert length(SideNav.semantic_entries(large, {0, 0})) == 2_502

    # Twice the rows: about twice the work. A tree walk per row (the old
    # find_by_id lookup) made it four times.
    ratio = reductions(fn -> SideNav.semantic_entries(large, {0, 0}) end) /
              reductions(fn -> SideNav.semantic_entries(small, {0, 0}) end)

    assert ratio < 3, "2,500 rows cost #{Float.round(ratio, 2)}× 1,250 rows"
  end

  test "index_by_id finds nested items, and the first of a repeated id wins" do
    tree = [
      %Item{id: "a", title: "A", children: [%Item{id: "b", title: "first B"}]},
      %Item{id: "b", title: "second B"}
    ]

    index = Item.index_by_id(tree)
    assert index["b"].title == "first B"
    assert index["a"].title == "A"
    assert index["b"] == Item.find_by_id(tree, "b")
  end

  defp reductions(fun) do
    {:reductions, r0} = Process.info(self(), :reductions)
    fun.()
    {:reductions, r1} = Process.info(self(), :reductions)
    r1 - r0
  end
end
