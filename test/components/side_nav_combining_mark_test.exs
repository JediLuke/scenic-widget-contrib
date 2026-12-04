defmodule ScenicWidgets.SideNav.CombiningMarkTest do
  use ExUnit.Case, async: true

  # The driver draws text codepoint by codepoint, without shaping: a combining
  # mark in a decomposed title ("e" + U+0301) is drawn as its own cell beside
  # its letter. A row draws its title composed (NFC), as the TextField draws
  # its lines (Merlinex M-621, M-624); the item's title stays as given.

  alias Scenic.Graph
  alias ScenicWidgets.SideNav.{Item, Renderizer, State}
  alias Widgex.Frame

  @decomposed "Café notes"
  @composed "Café notes"

  defp drawn_title(opts, id) do
    tree = [
      %Item{id: "all", title: "All", type: :folder, children: [
        %Item{id: "nfd", title: @decomposed, type: :page},
        %Item{id: "nfd_count", title: @decomposed <> " (2)", type: :page, suffix: " (2)"},
        %Item{id: "long", title: String.duplicate("é", 60), type: :page}
      ]}
    ]

    state =
      %{frame: Frame.new(pin: {0, 0}, size: {220, 600}), tree: tree, expanded: MapSet.new(["all"])}
      |> Map.merge(opts)
      |> State.new()

    graph = Renderizer.initial_render(Graph.build(), state)
    [primitive] = Graph.get(graph, String.to_atom("item_text_#{id}"))
    primitive.data
  end

  test "a decomposed title is drawn composed, with either overflow" do
    assert drawn_title(%{}, "nfd") == @composed
    assert drawn_title(%{overflow_x: :truncate}, "nfd") == @composed
    assert drawn_title(%{overflow_x: :truncate}, "nfd_count") == @composed <> " (2)"
  end

  test "a cut decomposed title is cut by its drawn letters and holds no lone mark" do
    title = drawn_title(%{overflow_x: :truncate}, "long")

    assert String.ends_with?(title, "...")
    refute String.contains?(title, "́")
    assert title == String.normalize(title, :nfc)
  end
end
