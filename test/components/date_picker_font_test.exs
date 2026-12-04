defmodule ScenicWidgets.DatePickerFontTest do
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias Scenic.Primitive
  alias ScenicWidgets.DatePicker

  defp state(overrides) do
    Map.merge(
      %{
        id: :due,
        width: 150,
        height: 32,
        selected: nil,
        placeholder: "Due date",
        open: true,
        hover: nil,
        today: ~D[2026-11-24],
        colors: DatePicker.default_colors(),
        font: nil,
        font_size: 13,
        display_month: ~D[2026-11-01]
      },
      overrides
    )
  end

  defp root_font(graph), do: Primitive.get_style(Graph.get!(graph, :_root_), :font)

  defp text_named(graph, words) do
    [p] = Graph.find(graph, fn _id -> true end) |> Enum.filter(&(Primitive.get(&1) == words))
    p
  end

  test "with no font the picker draws in the default font, its button text at 13 px" do
    graph = DatePicker.render(state(%{}))

    assert root_font(graph) == nil
    placeholder = text_named(graph, "Due date")
    assert Primitive.get_style(placeholder, :font_size) == 13
    assert Primitive.get_transform(placeholder, :translate) == {10, 21.0}
  end

  test "a host's font reaches every text, and font_size sizes the button text" do
    graph = DatePicker.render(state(%{font: :roboto_mono, font_size: 16}))

    assert root_font(graph) == :roboto_mono
    placeholder = text_named(graph, "Due date")
    assert Primitive.get_style(placeholder, :font_size) == 16
    assert Primitive.get_transform(placeholder, :translate) == {10, 22.0}
    # The calendar's own scale is kept: its day numbers stay at 12 px.
    assert Primitive.get_style(text_named(graph, "24"), :font_size) == 12
  end
end
