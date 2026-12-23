defmodule ScenicWidgets.TextField.PlaceholderTest do
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.TextField.{Renderer, State}
  alias Widgex.Frame

  defp field(text, opts) do
    %{
      id: :field,
      frame: Frame.new(%{pin: {0, 0}, size: {300, 80}}),
      initial_text: text,
      show_line_numbers: false,
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    }
    |> Map.merge(Map.new(opts))
    |> State.new()
    |> Renderer.prepare_display_cache()
  end

  defp says(graph),
    do: for(%{data: text} <- Graph.get(graph, :placeholder_text), do: text)

  for mode <- [:single_line, :multi_line] do
    test "an empty #{mode} field says what it is for, until there is something in it" do
      empty = field("", mode: unquote(mode), placeholder: "Message")
      filled = field("x", mode: unquote(mode), placeholder: "Message")
      graph = Renderer.initial_render(Graph.build(), empty)
      assert says(graph) == ["Message"]
      graph = Renderer.update_render(graph, empty, filled)
      assert says(graph) == []
      assert says(Renderer.update_render(graph, filled, empty)) == ["Message"]
    end
  end

  test "an empty line of several is no empty field, and a document has no placeholder" do
    several = field("\n", mode: :multi_line, placeholder: "Message")
    assert says(Renderer.initial_render(Graph.build(), several)) == []
    assert says(Renderer.initial_render(Graph.build(), field("", mode: :multi_line))) == []
  end
end
