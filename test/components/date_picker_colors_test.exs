defmodule ScenicWidgets.DatePickerColorsTest do
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.DatePicker

  @today ~D[2026-11-24]

  defp state(overrides \\ %{}) do
    Map.merge(
      %{
        id: :due,
        width: 150,
        height: 32,
        selected: ~D[2026-11-10],
        placeholder: "Due date",
        open: true,
        hover: nil,
        today: @today,
        colors: DatePicker.default_colors(),
        font: nil,
        font_size: 13,
        display_month: ~D[2026-11-01]
      },
      overrides
    )
  end

  defp rgba(colour), do: Scenic.Color.to_rgba(colour)

  defp fills(graph) do
    Graph.reduce(graph, MapSet.new(), fn p, acc ->
      case Scenic.Primitive.get_style(p, :fill) do
        {:color, rgba} -> MapSet.put(acc, rgba)
        _ -> acc
      end
    end)
  end

  defp strokes(graph) do
    Graph.reduce(graph, MapSet.new(), fn p, acc ->
      case Scenic.Primitive.get_style(p, :stroke) do
        {_w, {:color, rgba}} -> MapSet.put(acc, rgba)
        _ -> acc
      end
    end)
  end

  test "with no colors the picker draws its old literals" do
    f = fills(DatePicker.render(state()))

    assert rgba({50, 50, 60}) in fills(DatePicker.render(state(%{open: false})))

    for c <- [{55, 55, 68}, {45, 48, 58}, {55, 55, 65}, {80, 120, 180}, {70, 130, 100}] do
      assert rgba(c) in f, "expected #{inspect(c)} in #{inspect(MapSet.to_list(f))}"
    end

    assert rgba(:white) in f
    refute rgba({1, 2, 3}) in f
  end

  test "a host's colors replace the defaults it names, and only those" do
    colors =
      DatePicker.merge_colors(DatePicker.default_colors(), %{
        bg: {1, 1, 1},
        dropdown_bg: {2, 2, 2},
        day_bg: {3, 3, 3},
        day_selected: {4, 4, 4},
        day_selected_text: {5, 5, 5},
        text: {6, 6, 6},
        clear_btn_text: {8, 8, 8},
        day_name_text: {10, 10, 10},
        not_a_key: {9, 9, 9}
      })

    refute Map.has_key?(colors, :not_a_key)

    graph = DatePicker.render(state(%{open: true, colors: colors}))
    f = fills(graph)

    for c <- [{2, 2, 2}, {3, 3, 3}, {4, 4, 4}, {5, 5, 5}, {6, 6, 6}, {8, 8, 8}, {10, 10, 10}] do
      assert rgba(c) in f, "expected #{inspect(c)} in #{inspect(MapSet.to_list(f))}"
    end

    # bg_open is still the default (the picker is open), and the old literals
    # that were replaced are gone.
    assert rgba({55, 55, 68}) in f
    refute rgba({45, 48, 58}) in f
    refute rgba({55, 55, 65}) in f
    refute rgba(:white) in f
  end

  test "the closed button draws bg and text from colors" do
    colors =
      DatePicker.merge_colors(DatePicker.default_colors(), %{bg: {1, 1, 1}, text: {6, 6, 6}})

    f = fills(DatePicker.render(state(%{open: false, colors: colors})))
    assert rgba({1, 1, 1}) in f
    assert rgba({6, 6, 6}) in f
  end

  test "today's ring is drawn only when the host gives one" do
    refute rgba({7, 7, 7}) in strokes(DatePicker.render(state()))

    colors = DatePicker.merge_colors(DatePicker.default_colors(), %{day_today_ring: {7, 7, 7}})
    assert rgba({7, 7, 7}) in strokes(DatePicker.render(state(%{colors: colors})))
  end

  test "merge_colors ignores anything but a map" do
    assert DatePicker.merge_colors(DatePicker.default_colors(), nil) ==
             DatePicker.default_colors()
  end
end
