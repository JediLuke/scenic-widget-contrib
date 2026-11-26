defmodule ScenicWidgets.SideNav.ItemFlattenTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.SideNav.{Item, State}
  alias Widgex.Frame

  defp page(id), do: %Item{id: id, title: id, type: :page}
  defp group(id, children), do: %Item{id: id, title: id, type: :group, children: children}

  # Merlinex M-185: once an item had children, the walk reversed its
  # accumulator mid-way and the rest of the tree came out scrambled.
  test "flatten/1 lists the tree in order, each item before its children" do
    tree = [
      page("a"),
      group("b", [page("b1"), group("b2", [page("b2x"), page("b2y")]), page("b3")]),
      page("c"),
      group("d", [page("d1")]),
      page("e")
    ]

    assert tree |> Item.flatten() |> Enum.map(& &1.id) ==
             ~w(a b b1 b2 b2x b2y b3 c d d1 e)
  end

  test "flatten/1 of a flat list keeps its order" do
    assert [page("x"), page("y"), page("z")] |> Item.flatten() |> Enum.map(& &1.id) == ~w(x y z)
  end

  test "all_item_ids/1 follows the tree's order" do
    tree = [group("g", [page("g1"), page("g2")]), page("h")]
    state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 400}), tree: tree})
    assert ScenicWidgets.SideNav.Api.all_item_ids(state) == ~w(g g1 g2 h)
  end
end
