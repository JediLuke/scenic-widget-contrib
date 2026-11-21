defmodule ScenicWidgets.TextField.WrapHangingSpacesTest do
  # QA B-256: word wrap swallows the spaces at a break. A caret among them
  # (between two of them, or after one typed right at the wrap point) must
  # still move on screen: the spaces hang off the end of the row above.
  use ExUnit.Case, async: true
  alias ScenicWidgets.TextField.{Renderer, State}
  alias Scenic.Graph
  alias Widgex.Frame

  defp wrapped_state(text) do
    State.new(%{
      id: :editor,
      frame: Frame.new(%{pin: {0, 0}, size: {500, 300}}),
      initial_text: text,
      wrap_mode: :word,
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
    |> Map.put(:focused, true)
    |> Renderer.prepare_display_cache()
  end

  # How many a's fill one wrapped row at this width.
  defp row_columns do
    wrapped_state(String.duplicate("a", 400)) |> Renderer.display_row_text(1) |> String.length()
  end

  defp caret_x(state) do
    [caret] = Graph.get(Renderer.initial_render(Graph.build(), state), :cursor)
    {x, _y} = Scenic.Primitive.get_transform(caret, :translate)
    x
  end

  test "a caret between two spaces swallowed at a break hangs past the row's end" do
    cols = row_columns()
    state = wrapped_state(String.duplicate("a", cols) <> "  def")

    assert Renderer.display_row_text(state, 1) == String.duplicate("a", cols)
    assert Renderer.display_row_text(state, 2) == "def"

    assert Renderer.source_to_display_cursor(state, {1, cols + 1}) == {1, cols + 1}
    assert Renderer.source_to_display_cursor(state, {1, cols + 2}) == {1, cols + 2}
    assert Renderer.source_to_display_cursor(state, {1, cols + 3}) == {2, 1}
    assert Renderer.display_to_source_cursor(state, {1, cols + 2}) == {1, cols + 2}

    xs = for col <- (cols + 1)..(cols + 3), do: caret_x(%{state | cursor: {1, col}})
    assert xs == Enum.uniq(xs), "two caret steps drew in the same place: #{inspect(xs)}"
  end

  test "a caret after a space typed at the wrap point stays at that row's end" do
    cols = row_columns()
    state = wrapped_state(String.duplicate("b", 3) <> " " <> String.duplicate("a", cols) <> " ")

    assert Renderer.display_row_text(state, 2) == String.duplicate("a", cols)
    assert Renderer.source_to_display_cursor(state, {1, cols + 6}) == {2, cols + 2}

    at_end = caret_x(%{state | cursor: {1, cols + 5}})
    after_space = caret_x(%{state | cursor: {1, cols + 6}})
    assert after_space > at_end, "the caret after the space went back to x #{after_space}"
  end

  test "a selection holding only the swallowed spaces is painted" do
    cols = row_columns()

    state =
      wrapped_state(String.duplicate("a", cols) <> "  def")
      |> Map.put(:selection, %{start: {1, cols + 1}, end: {1, cols + 3}})

    graph = Renderer.initial_render(Graph.build(), state)
    assert Graph.get(graph, {:selection_highlight, 1}) != []
  end

  # QA B-259: clicks and Up/Down clamp a column to the row; the hanging spaces
  # are part of the row as drawn.
  test "a row's last caret column counts the spaces that hang off its end" do
    cols = row_columns()
    state = wrapped_state(String.duplicate("a", cols) <> "  def")

    assert Renderer.display_row_last_col(state, 1) == cols + 2
    assert Renderer.display_row_last_col(state, 2) == 4

    typed_space = wrapped_state(String.duplicate("a", cols) <> " ")
    assert Renderer.display_row_last_col(typed_space, 1) == cols + 2

    one_space = wrapped_state(String.duplicate("a", cols) <> " def")
    assert Renderer.display_row_last_col(one_space, 1) == cols + 1
  end

  # QA B-260: a search match the wrap breaks is lit on each row it covers,
  # the space swallowed at the break hanging off the first row.
  test "a search match broken by the wrap is painted on both of its rows" do
    cols = row_columns()
    lead = String.duplicate("a", cols - 6)

    state =
      wrapped_state(lead <> " foo bar baz")
      |> Map.merge(%{search_matches: [{1, cols - 4, "foo bar"}], search_current_index: 0})

    assert Renderer.display_row_text(state, 1) == lead <> " foo"
    assert Renderer.display_row_text(state, 2) == "bar baz"

    graph = Renderer.initial_render(Graph.build(), state)
    space = State.string_width(state, " ")

    assert [%{data: {w1, _}} = first] = Graph.get(graph, {:search_match, 0})
    {x1, _} = Scenic.Primitive.get_transform(first, :translate)
    row_end = 10 + State.string_width(state, lead <> " foo")
    assert_in_delta x1 + w1, row_end + space, 0.01

    row_two = Graph.get(graph, {:search_match, 0, 1})
    assert row_two != [], "nothing is lit on row 2, where `bar` is drawn"
    [%{data: {w2, _}} = second] = row_two
    {x2, _} = Scenic.Primitive.get_transform(second, :translate)
    assert x2 == 10
    assert_in_delta w2, State.string_width(state, "bar"), 0.01
  end
end
