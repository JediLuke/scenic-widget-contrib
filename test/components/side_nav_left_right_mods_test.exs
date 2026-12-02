defmodule ScenicWidgets.SideNav.LeftRightModsTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.SideNav
  alias ScenicWidgets.SideNav.{Item, State}
  alias Widgex.Frame

  # A focused SideNav whose outline sits on an expanded group's child row:
  # a plain Left would move it to the group, a plain Right would fold
  # nothing but is still the nav's.
  defp scene do
    child = %Item{id: "child", title: "child", type: :page}
    group = %Item{id: "group", title: "group", type: :group, children: [child]}
    tree = [group, %Item{id: "other", title: "other", type: :page}]
    frame = Frame.new(pin: {0, 0}, size: {200, 300})
    state = State.new(%{frame: frame, tree: tree, expanded: MapSet.new(["group"])})
    %Scenic.Scene{assigns: %{state: %{state | focused: true, focused_id: "child"}}}
  end

  # Merlinex gives Alt+Left to its story river ("back"): the sidebar leaves
  # its outline and its groups where they were (Merlinex M-367, F-285).
  test "Left and Right with a modifier are not the side nav's" do
    scene = scene()

    for key <- [:key_left, :key_right],
        mods <- [[:alt], [:ctrl], [:shift], [:meta], [:alt, :caps_lock], [:num_lock, :ctrl]] do
      assert {:noreply, ^scene} = SideNav.handle_input({:key, {key, 1, mods}}, nil, scene),
             "#{key} #{inspect(mods)}"
    end
  end
end
