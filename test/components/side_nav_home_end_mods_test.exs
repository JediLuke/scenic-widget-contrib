defmodule ScenicWidgets.SideNav.HomeEndModsTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.SideNav
  alias ScenicWidgets.SideNav.{Item, State}
  alias Widgex.Frame

  # A focused SideNav, its outline on the middle row.
  defp scene do
    tree = for n <- 1..3, do: %Item{id: "row-#{n}", title: "row #{n}", type: :page}
    state = State.new(%{frame: Frame.new(pin: {0, 0}, size: {200, 300}), tree: tree})
    %Scenic.Scene{assigns: %{state: %{state | focused: true, focused_id: "row-2"}}}
  end

  # Merlinex gives Ctrl+Home/Ctrl+End to its story river: the sidebar
  # leaves its outline where it was (Merlinex M-289, F-219).
  test "Home and End with a modifier are not the side nav's" do
    scene = scene()

    for key <- [:key_home, :key_end], mods <- [[:ctrl], [:shift], [:alt]] do
      assert {:noreply, ^scene} = SideNav.handle_input({:key, {key, 1, mods}}, nil, scene)
    end
  end
end
