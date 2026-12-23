defmodule ScenicWidgets.IconMenu.FiveMenusTest do
  use ExUnit.Case, async: true

  alias Scenic.{Graph, Primitive}
  alias ScenicWidgets.IconMenu.{Reducer, Renderer, State}
  alias ScenicWidgets.Menu.Model.Item
  alias Widgex.Frame

  @icons [:file, :vcs, :edit, :view, :help]
  @button 35

  defp state(align, theme \\ %{}) do
    State.new(%{
      frame: Frame.new(pin: {0, 0}, size: {length(@icons) * @button, @button}),
      align: align,
      menus:
        for(
          icon <- @icons,
          do: %{id: icon, icon: icon, items: [%Item{id: :"#{icon}_1", label: "First"}]}
        ),
      theme: Map.merge(%{icon_button_size: @button, max_dropdown_width: 600}, theme)
    })
  end

  test "five menus in a frame five buttons wide are all inside it, and all answer" do
    for align <- [:left, :right] do
      state = state(align)

      for {icon, i} <- Enum.with_index(@icons) do
        {x, _y, width, _height} = State.get_icon_button_bounds(state, icon)
        assert {x, width} == {i * @button, @button}
        middle = {x + width / 2, 10}
        assert State.point_in_icon_bar?(state, middle)
        assert State.find_hovered_icon(state, middle) == icon
      end

      refute State.point_in_icon_bar?(state, {5 * @button + 1, 10})
    end
  end

  test "the last menu opens like the others" do
    state = state(:right)
    {:noop, open} = Reducer.handle_click(state, {4 * @button + 5, 10})
    assert open.active_menu == :help
    dropdown = open.dropdown_bounds.help
    assert dropdown.x + dropdown.width == 5 * @button
    assert Graph.get(Renderer.initial_render(Graph.build(), open), :dropdown_group) != []
  end

  test "the branch icon is drawn, within its button, and takes the menu's colours" do
    colour = {10, 20, 30}
    graph = Renderer.initial_render(Graph.build(), state(:left, %{icon_color: colour}))
    strokes = Graph.get(graph, {:icon_text, :vcs})
    assert length(strokes) == 5
    refute Enum.any?(strokes, &(&1.module == Primitive.Text))
    nodes = Enum.filter(strokes, &(&1.module == Primitive.Circle))
    assert length(nodes) == 3

    for node <- nodes do
      {x, y} = node.transforms.translate
      assert x > 4 and x < @button - 4 and y > 4 and y < @button - 4
    end

    for p <- strokes,
        do: assert({_width, {:color, {:color_rgba, {10, 20, 30, 255}}}} = p.styles.stroke)
  end
end
