defmodule ScenicWidgets.TextField.ZeroWidthTest do
  # A field made 0 px wide (a host with no room for it: Merlinex's card title
  # in a window under ~545 px, M-575 / F-474) must take keys. Its scroll's
  # viewport was 0 wide, so the first key that redrew the sideways scrollbar
  # thumb divided by it (`update_h_scrollbar_thumb/7`) and crashed the field on
  # every key. A field resized to 0 never had this: the resize path keeps the
  # viewport at least 1 wide (`State.recalculate_scroll_viewport/1`).
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.TextField.{Reducer, Renderer, State}

  test "a field made 0 wide has a scroll viewport at least 1 wide, as a resized one does" do
    field = field(0)

    assert field.scroll.viewport_width >= 1
    assert field.scroll.viewport_width == resized(field(200), 0).scroll.viewport_width
  end

  test "a field made 0 wide redraws after a typed key" do
    field = field(0)
    graph = Renderer.initial_render(Graph.build(), field)

    {:event, {:text_changed, _, _}, typed} =
      Reducer.process_input(%{field | focus_time: nil}, {:codepoint, {"A", []}})

    assert %Graph{} = Renderer.update_render(graph, field, typed)
    assert typed.lines == ["New TidBitA"]
  end

  defp field(width) do
    State.new(%{
      id: :title,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {width, 40}}),
      # As Merlinex's card title: one line, never wrapped, in edit mode.
      mode: :single_line,
      input_mode: :direct,
      initial_text: "New TidBit",
      initial_cursor: {1, 11},
      editable: true,
      focused: true,
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
  end

  defp resized(state, width),
    do: State.recalculate_scroll_viewport(%{state | frame: Widgex.Frame.new(%{pin: {0, 0}, size: {width, 40}})})
end
