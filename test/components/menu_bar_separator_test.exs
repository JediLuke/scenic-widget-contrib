defmodule ScenicWidgets.MenuBar.SeparatorTest do
  # A separator, `:separator` (Merlinex M-450, F-360): a thin rule across a
  # row of its own. A press on it chooses nothing and leaves the menu open,
  # as a disabled item's does. A press on a disabled row of an open
  # sub-menu leaves the menu open too.
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.MenuBar.{OptimizedRenderizer, Reducer, State}

  # File's dropdown rows (item height 30, padding 5): "New" y 45..75, the
  # separator y 75..105, "Quit" y 105..135. "More" (a sub-menu) y 135..165.
  @separator_point {75, 90}
  @quit_point {75, 120}

  defp bar(items) do
    State.new(%{
      frame: %{pin: %{x: 0, y: 0}, size: %{width: 600, height: 40}},
      menu_map: %{file: {"File", items}}
    })
  end

  defp open(items), do: %{bar(items) | active_menu: :file}

  @items [{"new", "New"}, :separator, {"quit", "Quit"}]

  test "a separator keeps its row: the item under it stays where it would be under any item" do
    assert State.item_at(open([{"new", "New"}, {"x", "X"}, {"quit", "Quit"}]), @quit_point) == "quit"
    assert State.item_at(open(@items), @quit_point) == "quit"
  end

  test "a press on a separator chooses nothing and the menu stays open" do
    state = open(@items)
    assert State.item_at(state, @separator_point) == nil
    assert {:noop, %State{active_menu: :file}} = Reducer.handle_click(state, @separator_point)
    assert {:menu_item_clicked, "quit", _} = Reducer.handle_click(state, @quit_point)
  end

  test "the pointer over a separator lights nothing" do
    assert Reducer.handle_cursor_pos(open(@items), @separator_point).hovered_dropdown == nil
  end

  test "a separator is drawn as a line, with no text" do
    graph = OptimizedRenderizer.initial_render(Graph.build(), bar(@items))

    assert Graph.get!(graph, {:dropdown_item_bg, :file, "separator_1"})
    lines = Graph.find(graph, fn _id -> true end) |> Enum.filter(&match?(%{module: Scenic.Primitive.Line}, &1))
    assert length(lines) >= 1
    texts = Graph.find(graph, &match?({:dropdown_item_text, :file, _}, &1)) |> Enum.map(& &1.data)
    assert texts == ["New", "Quit"]
  end

  test "a press on a disabled row of an open sub-menu leaves the menu open" do
    items = [{"new", "New"}, :separator, {"quit", "Quit"},
             {:sub_menu, "More", [{"a", "Alpha"}, {"b", "Beta", :disabled}]}]

    state = %{open(items) | active_sub_menus: %{file: "submenu_more"}}
    # The sub-menu opens right of "More" (x 145.., rows from y 135 + 5).
    {sub_x, sub_y, _} = sub_origin(state)
    alpha = {sub_x + 50, sub_y + 5 + 15}
    beta = {sub_x + 50, sub_y + 5 + 45}

    assert {:ok, {_, _, "a"}} = State.point_in_sub_menu?(state, alpha)
    assert {:ok, {_, _, nil}} = State.point_in_sub_menu?(state, beta)

    assert {:noop, %State{active_menu: :file}} = Reducer.handle_click(state, beta)
    assert {:menu_item_clicked, "a", _} = Reducer.handle_click(state, alpha)
  end

  defp sub_origin(state) do
    # Find the sub-menu's top-left by scanning for its first row.
    pts = for x <- 100..400//5, y <- 100..300//5, do: {x, y}

    {x, y} =
      Enum.find(pts, fn p -> match?({:ok, {_, _, "a"}}, State.point_in_sub_menu?(state, p)) end)

    # Back to the sub-menu's own origin: rows start at its top + padding.
    {x - 5, y - 5, nil}
  end
end
