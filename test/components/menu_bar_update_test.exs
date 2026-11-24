defmodule ScenicWidgets.MenuBar.UpdateTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar

  # A host that names its MenuBar re-renders it with the same props on every
  # redraw (Merlinex: each card open and each search key). Those must not
  # rebuild the bar: before handle_update/3, Scenic ran init/3 again and the
  # whole bar was redrawn and re-registered each time.

  test "the same props leave the scene as it is: no rebuild, an open menu stays open" do
    data = props()
    state = %{MenuBar.State.new(data) | active_menu: :menu_0_file}
    scene = %Scenic.Scene{assigns: %{data: data, state: state, graph: :the_drawn_graph}}

    assert {:noreply, ^scene} = MenuBar.handle_update(props(), [], scene)
  end

  defp props(extra \\ []) do
    {:ok, data} =
      MenuBar.validate(%{
        frame: Widgex.Frame.new(pin: {0, 0}, size: {800, 40}),
        menu_map: [{:sub_menu, "File", [{"new", "New"}] ++ extra ++ [{"quit", "Quit"}]}]
      })

    data
  end
end
