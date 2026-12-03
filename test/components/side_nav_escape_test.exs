defmodule ScenicWidgets.SideNav.EscapeTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.SideNav.{Item, Reducer, State}
  alias Widgex.Frame

  defp state(data) do
    tree = for n <- 1..3, do: %Item{id: "row-#{n}", title: "row #{n}", type: :page}
    State.new(Map.merge(%{frame: Frame.new(pin: {0, 0}, size: {200, 300}), tree: tree}, data))
  end

  # Merlinex M-503 (F-407): after a row click the nav holds the keys; the
  # first Escape clears the row, the second lets the keys go, so the host's
  # PageUp/PageDown reach its other panes again.
  test "with escape_releases_keys, Escape clears the row, then lets go of the keys" do
    state = %{state(%{escape_releases_keys: true}) | focused: true, focused_id: "row-2"}

    state = Reducer.handle_key_escape(state)
    assert {state.focused, state.focused_id} == {true, nil}

    state = Reducer.handle_key_escape(state)
    assert {state.focused, state.focused_id} == {false, nil}
  end

  # Quillex's file tree: its root tracks who owns the keyboard, so the nav
  # keeps them over any number of Escapes.
  test "by default Escape only clears the row and the nav keeps the keys" do
    state = %{state(%{}) | focused: true, focused_id: "row-2"}

    state = state |> Reducer.handle_key_escape() |> Reducer.handle_key_escape()
    assert {state.focused, state.focused_id} == {true, nil}
  end
end
