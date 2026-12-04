defmodule ScenicWidgets.TextField.EllipsisTest do
  # Merlinex M-37: a single-line field asked for `ellipsis: true` draws its
  # line from the start, cut with "…", whenever it is not focused, whatever the
  # editor last scrolled to; focus draws the whole line again.
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.TextField.{Renderer, State}
  alias Widgex.Frame

  @long "Supercalifragilisticexpialidocious " <> String.duplicate("and a title that runs on ", 8) <> "END"

  defp state(opts) do
    State.new(
      Map.merge(
        %{
          id: :title,
          frame: Frame.new(pin: {0, 0}, size: {300, 28}),
          initial_text: @long,
          mode: :single_line,
          font: %{
            name: :ibm_plex_mono,
            size: 18,
            path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
          }
        },
        opts
      )
    )
    |> Renderer.prepare_display_cache()
  end

  defp drawn(graph) do
    [prim] = Graph.get(graph, {:text_line, 1})
    prim.data
  end

  defp content_x(graph) do
    [group] = Graph.get(graph, :text_content)
    {x, _y} = Scenic.Primitive.get_transform(group, :translate)
    x
  end

  defp scrolled_to_end(state), do: %{state | scroll: %{state.scroll | offset_x: 900}}

  test "out of focus, the line starts at its start and ends in an ellipsis that fits" do
    s = state(%{ellipsis: true}) |> scrolled_to_end()
    graph = Renderer.initial_render(Graph.build(), s)
    text = drawn(graph)

    assert String.starts_with?(text, "Supercal")
    assert String.ends_with?(text, "…")
    assert State.string_width(s, text) <= 300 - 20
    assert content_x(graph) == 0
  end

  test "a line that fits is drawn whole, with no ellipsis" do
    s = state(%{ellipsis: true, initial_text: "Short title"})
    assert drawn(Renderer.initial_render(Graph.build(), s)) == "Short title"
  end

  test "focused, the whole line is drawn at the editor's scroll" do
    s = state(%{ellipsis: true, focused: true}) |> scrolled_to_end()
    graph = Renderer.initial_render(Graph.build(), s)
    assert drawn(graph) == @long
    assert content_x(graph) == -900
  end

  test "losing focus redraws the line cut; gaining it draws it whole again" do
    focused = state(%{ellipsis: true, focused: true}) |> scrolled_to_end()
    graph = Renderer.initial_render(Graph.build(), focused)

    blurred = State.blur(focused)
    graph = Renderer.update_render(graph, focused, blurred)
    assert String.ends_with?(drawn(graph), "…")
    assert content_x(graph) == 0

    graph = Renderer.update_render(graph, blurred, State.focus(blurred))
    assert drawn(graph) == @long
    assert content_x(graph) == -900
  end

  test "without the option a field is drawn as before" do
    s = state(%{}) |> scrolled_to_end()
    graph = Renderer.initial_render(Graph.build(), s)
    assert drawn(graph) == @long
    assert content_x(graph) == -900
  end

  # Merlinex M-490 (F-395): where the cut falls just after a space the line
  # read "sigma …"; the space before the ellipsis is dropped, as the sidebar's
  # own cut titles do. Mono advance: every start length meets the cut once.
  test "a cut that falls after a space draws no gap before the ellipsis" do
    s = state(%{ellipsis: true})

    fits =
      for n <- 1..30 do
        State.fit_with_ellipsis(s, String.duplicate("a", n) <> " " <> @long, 200)
      end

    assert Enum.any?(fits, &String.ends_with?(&1, "a…")) and
             Enum.all?(fits, &(not String.match?(&1, ~r/\s…$/u))),
           inspect(fits)

    assert Enum.all?(fits, &(State.string_width(s, &1) <= 200))
  end
  # Merlinex M-489 (F-394): a press on the cut line goes to the letter drawn
  # under the pointer, not to where the editor's old scroll would put it.
  describe "a press on a cut line" do
    defp press(state, x),
      do: ScenicWidgets.TextField.Reducer.process_input(state, {:cursor_button, {:btn_left, 1, [], {x, 14}}})

    # The x (field-local) of character `col` (1-based) of the
    # line drawn from its start, just past its left edge (a caret goes before
    # the nearer letter): the text's inset is 10 px.
    defp x_of(state, col),
      do: 10 + State.string_width(state, String.slice(@long, 0, col - 1)) + State.char_width(state, "a") / 4

    test "puts the caret on the letter drawn there and draws the line from its start" do
      s = state(%{ellipsis: true}) |> scrolled_to_end()
      assert State.cut?(s)

      {:event, {:focus_gained, :title}, pressed} = press(s, x_of(s, 6))

      assert pressed.cursor == {1, 6}
      assert pressed.scroll.offset_x == 0
      assert pressed.focused
    end

    test "a field without ellipsis still maps the press through its scroll" do
      s = state(%{}) |> scrolled_to_end()
      refute State.cut?(s)

      {:event, {:focus_gained, :title}, pressed} = press(s, x_of(s, 6))

      {1, col} = pressed.cursor
      assert col > 6
      assert pressed.scroll.offset_x == 900
    end

    test "a focused cut field (drawn whole) keeps its scroll on a press" do
      s = state(%{ellipsis: true, focused: true}) |> scrolled_to_end()
      refute State.cut?(s)
      assert State.drawn_scroll(s) == s
    end
  end
end
