defmodule ScenicWidgets.ListSelectorItemIdTest do
  # Merlinex F-497: a host re-reads its rows while the dialog is open (another
  # program wrote storage). The highlight must stay on the item the user chose,
  # not on the row index, or the next Enter/Space acts on a different item.
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.State

  defp row(name), do: %{uuid: "id-" <> name, name: name, checked: false}
  defp rows(names), do: Enum.map(names, &row/1)

  defp state(names, opts \\ []) do
    State.new(Map.merge(%{frame: %{size: {1600, 1300}}, checkable: true, item_id_key: :uuid, items: rows(names)}, Map.new(opts)))
  end

  defp selected_name(s), do: State.selected_item(s).name

  test "a row added above the highlight keeps the highlight on its item" do
    s = State.set_selected(state(~w(Bravo Charlie Delta)), 1)
    s = State.put_items(s, rows(~w(Alpha Bravo Charlie Delta)))
    assert s.selected_index == 2
    assert selected_name(s) == "Charlie"
  end

  test "a row removed above the highlight keeps the highlight on its item" do
    s = State.set_selected(state(~w(Bravo Charlie Delta Echo)), 2)
    s = State.put_items(s, rows(~w(Charlie Delta Echo)))
    assert s.selected_index == 1
    assert selected_name(s) == "Delta"
  end

  test "a row added below, or a tick changed, leaves the highlight where it is" do
    s = State.set_selected(state(~w(Bravo Charlie)), 1)
    s = State.put_items(s, [row("Bravo"), %{row("Charlie") | checked: true}, row("Delta")])
    assert s.selected_index == 1
    assert State.selected_item(s).checked
  end

  # Merlinex F-503: lighting a neighbour would let the next Space tick a row
  # the user never chose, so nothing is lit until they arrow again.
  test "the highlighted item gone clears the highlight, so Space and Enter tick nothing" do
    s = State.set_selected(state(~w(Bravo Charlie Delta)), 2)
    s = State.put_items(s, rows(~w(Bravo Charlie)))
    assert s.selected_index == nil
    assert State.selected_item(s) == nil
  end

  test "the highlighted item gone from the middle lights no neighbour" do
    s = State.set_selected(state(~w(Alpha Bravo Charlie)), 2)
    s = State.put_items(s, rows(~w(Alpha Alpha2 Bravo)))
    assert s.selected_index == nil
    assert s.hover_index == nil
  end

  test "after the highlight is cleared, Down lights the first row again" do
    s = State.set_selected(state(~w(Bravo Charlie Delta)), 1)
    s = State.put_items(s, rows(~w(Bravo Delta)))
    assert s.selected_index == nil
    assert selected_name(State.select_next(s)) == "Bravo"
  end

  test "the list scrolls with the highlighted item, so it stays on the row where it was drawn" do
    names = Enum.map(1..12, &"L#{String.pad_leading("#{&1}", 2, "0")}")
    s = state(names) |> State.set_selected(6) |> State.scroll_to_selected()
    offset = s.scroll_offset
    assert offset > 0
    s = State.put_items(s, rows(["L00" | names]))
    assert selected_name(s) == "L07"
    assert s.scroll_offset == offset + s.dimensions.item_height
    assert s.hover_index == nil
  end

  test "without an item_id_key the highlight keeps its index, as before" do
    s = State.set_selected(state(~w(Bravo Charlie Delta), item_id_key: nil), 1)
    s = State.put_items(s, rows(~w(Alpha Bravo Charlie Delta)))
    assert s.selected_index == 1
  end
end
