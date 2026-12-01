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

    for key <- [:key_home, :key_end],
        mods <- [[:ctrl], [:shift], [:alt], [:ctrl, :caps_lock], [:num_lock, :ctrl]] do
      assert {:noreply, ^scene} = SideNav.handle_input({:key, {key, 1, mods}}, nil, scene)
    end
  end

  # The local driver lists Caps Lock and Num Lock while they are on: plain
  # Home/End still move the outline then (M-289 review).
  test "a lock key alone is no modifier" do
    for mods <- [[], [:caps_lock], [:num_lock], [:caps_lock, :num_lock]] do
      assert SideNav.plain_key?(mods), inspect(mods)
    end

    for mods <- [[:ctrl], [:shift], [:alt], [:meta], [:ctrl, :caps_lock], [:num_lock, :shift]] do
      refute SideNav.plain_key?(mods), inspect(mods)
    end
  end
end
