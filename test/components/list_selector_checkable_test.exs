defmodule ScenicWidgets.ListSelectorCheckableTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.{State, Renderer}

  defp state(opts \\ []) do
    State.new(
      Map.merge(
        %{
          frame: %{size: {1600, 1300}},
          checkable: true,
          items: [
            %{name: "Alpha", checked: true},
            %{name: "Beta", checked: false},
            %{name: "Gamma", checked: false}
          ]
        },
        Map.new(opts)
      )
    )
  end

  describe "checkable mode" do
    test "is off unless asked for, so a plain list selector is unchanged" do
      refute State.new(%{frame: %{size: {800, 600}}, items: []}).checkable
      assert state().checkable
    end

    test "checked?/2 reads the item's checked key" do
      s = state()
      assert State.checked?(s, Enum.at(s.items, 0))
      refute State.checked?(s, Enum.at(s.items, 1))
    end

    test "checked?/2 reads a custom checked key" do
      s = state(checked_key: :member?, items: [%{name: "A", member?: true}])
      assert State.checked?(s, hd(s.items))
    end

    test "toggle/2 flips one row, selects it, and returns the item as it now is" do
      {item, s} = State.toggle(state(), 1)
      assert item == %{name: "Beta", checked: true}
      assert s.selected_index == 1
      assert Enum.map(s.items, & &1.checked) == [true, true, false]

      {item, s} = State.toggle(s, 0)
      assert item == %{name: "Alpha", checked: false}
      assert Enum.map(s.items, & &1.checked) == [false, true, false]
    end

    test "put_items/2 takes the host's items and keeps the selection and scroll" do
      s = %{state() | selected_index: 2, scroll_offset: 10}
      s = State.put_items(s, [%{name: "Alpha", checked: false}, %{name: "Beta", checked: true}, %{name: "Gamma", checked: true}])
      assert Enum.map(s.items, & &1.checked) == [false, true, true]
      assert s.selected_index == 2
      assert s.scroll_offset == 10
    end

    test "put_items/2 clamps a selection past the end of a shorter list" do
      s = State.put_items(%{state() | selected_index: 2}, [%{name: "Alpha", checked: true}])
      assert s.selected_index == 0
      assert State.put_items(s, []).selected_index == nil
    end
  end

  describe "render" do
    test "a checkable list draws a tick box per row, ticked only on checked rows" do
      graph = Renderer.render(state())
      assert ids(graph, :list_selector_tick_box) |> length() == 3
      assert ids(graph, :list_selector_tick) |> length() == 1
    end

    test "a plain list draws no tick boxes" do
      graph = Renderer.render(state(checkable: false))
      assert ids(graph, :list_selector_tick_box) == []
    end
  end

  defp ids(graph, id), do: Scenic.Graph.get(graph, id)
end
