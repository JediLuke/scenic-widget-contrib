defmodule ScenicWidgets.TextField.DecorationsTest do
  # Row decorations — filler rows, line backgrounds, spans within a line and
  # gutter marks — against the display projection, with wrap and folds.
  use ExUnit.Case, async: true

  alias Scenic.Graph
  alias ScenicWidgets.TextField.{Decorations, Reducer, Renderer, State}
  alias Widgex.Frame

  @lines ["defmodule A do", "  def x do", "    :ok", "  end", "end", "tail"]

  @decorations %{
    fill: %{1 => 1, 3 => 2, 7 => 1},
    line_bg: %{3 => :added, 5 => :changed},
    ranges: %{5 => [{0, 2, :changed}]},
    marks: %{3 => "+", 5 => "~"},
    line_count: 6
  }

  defp state(lines, opts \\ []) do
    State.new(
      Map.merge(
        %{
          id: :editor,
          frame: Frame.new(%{pin: {0, 0}, size: {500, 300}}),
          initial_text: Enum.join(lines, "\n"),
          wrap_mode: :none,
          tab_width: 4,
          show_line_numbers: true,
          font: %{
            name: :ibm_plex_mono,
            size: 16,
            path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
          }
        },
        Map.new(opts)
      )
    )
    |> Map.put(:focused, true)
    |> Renderer.prepare_display_cache()
  end

  # The payload with the parts a test does not care about left empty.
  defp payload(parts),
    do: Map.merge(%{fill: %{}, line_bg: %{}, ranges: %{}, marks: %{}}, parts)

  defp decorate(state, parts) do
    decorations =
      Decorations.new(payload(Map.put_new(parts, :line_count, length(state.lines))))

    %{state | decorations: decorations}
    |> State.recalculate_line_number_width()
    |> State.recalculate_scroll_viewport()
    |> Reducer.update_scroll_content_size()
    |> Renderer.prepare_display_cache()
  end

  defp fold(state, line) do
    {:event, _event, folded} = Reducer.process_action(state, {:toggle_fold, line})
    folded |> Reducer.update_scroll_content_size() |> Renderer.prepare_display_cache()
  end

  defp translate(primitive), do: Map.get(primitive.transforms, :translate)

  describe "the projection" do
    test "filler rows sit before their line and after the last, and are named so" do
      decorated = decorate(state(@lines), @decorations)

      assert decorated.display_line_mapping == [
               {1, :filler},
               {1, :first},
               {2, :first},
               {3, :filler},
               {3, :filler},
               {3, :first},
               {4, :first},
               {5, :first},
               {6, :first},
               {6, :filler}
             ]

      assert decorated.display_lines ==
               ["", "defmodule A do", "  def x do", "", "", "    :ok", "  end", "end", "tail", ""]

      assert Renderer.display_row_count(decorated) == 10
    end

    test "without decorations the projection is what it was" do
      plain = state(@lines)
      assert plain.display_line_mapping == Enum.map(1..6, &{&1, :first})

      assert decorate(plain, %{line_bg: %{2 => :added}}).display_line_mapping ==
               plain.display_line_mapping
    end

    test "source and display positions map both ways around filler" do
      decorated = decorate(state(@lines), @decorations)

      assert Renderer.source_to_display_cursor(decorated, {1, 3}) == {2, 3}
      assert Renderer.source_to_display_cursor(decorated, {3, 5}) == {6, 5}
      assert Renderer.source_to_display_cursor(decorated, {6, 5}) == {9, 5}

      assert Renderer.display_to_source_cursor(decorated, {2, 3}) == {1, 3}
      assert Renderer.display_to_source_cursor(decorated, {6, 5}) == {3, 5}

      # Filler is the nearest row that has text.
      assert for(row <- [1, 4, 5, 10], do: Renderer.nearest_text_row(decorated, row)) ==
               [2, 3, 6, 9]

      assert Renderer.display_to_source_cursor(decorated, {4, 9}) == {2, 9}
      assert Renderer.display_to_source_cursor(decorated, {5, 9}) == {3, 8}

      for row <- [1, 4, 5, 10], do: assert(Renderer.row_kind(decorated, row) == :filler)
      for row <- [2, 3, 6, 7, 8, 9], do: assert(Renderer.row_kind(decorated, row) == :first)
      for row <- [0, 11], do: assert(Renderer.row_kind(decorated, row) == nil)
      assert Renderer.display_row_last_col(decorated, 4) == 1
    end

    test "content height counts rows, not lines" do
      plain = state(@lines) |> Reducer.update_scroll_content_size()
      decorated = decorate(plain, @decorations)
      line_height = State.line_height(plain)

      assert decorated.scroll.content_height - plain.scroll.content_height == 4 * line_height
    end

    test "with a fold: filler before a hidden line is hidden, the summary row survives" do
      folded = decorate(state(@lines), @decorations) |> fold(2)

      assert folded.display_line_mapping == [
               {1, :filler},
               {1, :first},
               {2, :first},
               {2, :fold_summary},
               {4, :first},
               {5, :first},
               {6, :first},
               {6, :filler}
             ]

      assert Renderer.fold_placeholder_row?(folded, 4)
      refute Renderer.fold_placeholder_row?(folded, 1)
      refute Renderer.fold_placeholder_row?(folded, 8)
      assert Renderer.source_to_display_cursor(folded, {5, 1}) == {6, 1}
    end

    test "a folded last line keeps its summary when filler follows it" do
      lines = ["a", "b do", "  c"]
      folded = decorate(state(lines), %{fill: %{4 => 2}}) |> fold(2)

      assert folded.display_line_mapping ==
               [{1, :first}, {2, :first}, {2, :fold_summary}, {2, :filler}, {2, :filler}]

      assert Renderer.fold_placeholder_row?(folded, 3)
      refute Renderer.fold_placeholder_row?(folded, 4)
    end

    # Collapsed, the document may be no longer than the view, which is then at 0.
    # That was not the user's doing, whichever goes first: the decorations or the
    # settings that came with them.
    test "the line at the top is still known when the lines above it are no longer collapsed" do
      lines = for n <- 1..200, do: "line #{n}"
      open = state(lines)
      offset = 94 * State.line_height(open) + 3
      open = %{open | scroll: %{open.scroll | offset_y: offset}}
      laid_out = Reducer.keep_top_line(open, open)
      assert {{95, 1}, 3, ^offset} = laid_out.top_anchor

      collapsed =
        Reducer.put_decorations(laid_out, %{
          fill: %{},
          line_bg: %{},
          ranges: %{},
          marks: %{},
          line_count: 200,
          collapsed: %{
            1 => %{count: 110, label: "110 lines"},
            120 => %{count: 81, label: "81 lines"}
          }
        })

      assert collapsed.scroll.offset_y == 0

      shown = Reducer.put_decorations(collapsed, nil)
      again = Reducer.keep_top_line(shown, shown)
      assert trunc(again.scroll.offset_y / State.line_height(again)) + 1 == 95
    end

    test "with word wrap: filler sits before the line's first row only" do
      lines = ["one", "alpha beta gamma delta epsilon zeta", "three"]

      wrapped =
        state(lines,
          wrap_mode: :word,
          show_line_numbers: false,
          frame: Frame.new(%{pin: {0, 0}, size: {260, 300}})
        )
        |> decorate(%{fill: %{2 => 2}, line_bg: %{2 => :changed}})

      assert wrapped.display_lines ==
               ["one", "", "", "alpha beta gamma delta", "epsilon zeta", "three"]

      assert wrapped.display_line_mapping ==
               [{1, :first}, {2, :filler}, {2, :filler}, {2, :first}, {2, :wrap}, {3, :first}]

      # "epsilon" starts at source column 24.
      assert Renderer.source_to_display_cursor(wrapped, {2, 24}) == {5, 1}
      assert Renderer.display_to_source_cursor(wrapped, {5, 1}) == {2, 24}
      assert Renderer.display_to_source_cursor(wrapped, {3, 4}) == {2, 4}
    end
  end

  describe "the caret" do
    test "Up and Down step over filler rows (direct mode)" do
      decorated = %{decorate(state(@lines), @decorations) | cursor: {2, 3}}

      {:noop, down} = Reducer.process_input(decorated, {:key, {:key_down, 1, []}})
      assert down.cursor == {3, 3}

      {:noop, up} = Reducer.process_input(down, {:key, {:key_up, 1, []}})
      assert up.cursor == {2, 3}
    end

    test "Up at the first line and Down at the last stay put beside edge filler" do
      decorated = decorate(state(@lines), @decorations)

      {:noop, top} =
        Reducer.process_input(%{decorated | cursor: {1, 2}}, {:key, {:key_up, 1, []}})

      assert top.cursor == {1, 2}

      {:noop, bottom} =
        Reducer.process_input(%{decorated | cursor: {6, 2}}, {:key, {:key_down, 1, []}})

      assert bottom.cursor == {6, 2}
    end

    test "store-backed Up/Down send the line beyond the filler" do
      decorated =
        %{decorate(state(@lines, input_mode: :store_backed), @decorations) | cursor: {2, 3}}

      assert {:display_move, _goal, {:set_cursor, {3, 3}}} =
               Reducer.input_to_buffer_action(decorated, {:key, {:key_down, 1, []}})

      assert {:display_move, _goal, {:select_to, {3, 3}}} =
               Reducer.input_to_buffer_action(decorated, {:key, {:key_down, 1, [:shift]}})
    end

    test "Down past a fold and its neighbouring filler lands on the next text row" do
      folded = %{(decorate(state(@lines), @decorations) |> fold(2)) | cursor: {2, 1}}
      {:noop, down} = Reducer.process_input(folded, {:key, {:key_down, 1, []}})
      assert down.cursor == {4, 1}
    end

    test "Page Down that ends on filler lands on text" do
      tall = Enum.map(1..40, &"line #{&1}")
      # The page is 18 rows: row 19 is inside the filler above line 18.
      decorated = decorate(state(tall), %{fill: %{18 => 5}})

      assert {:display_move, _goal, {:set_cursor, cursor}} =
               Reducer.input_to_buffer_action(decorated, {:key, {:key_pagedown, 1, []}})

      assert cursor == {18, 1}
    end

    test "a click on a filler row lands on the nearest row with text, at the pointer" do
      decorated = decorate(state(@lines), @decorations)
      line_height = State.line_height(decorated)
      x = decorated.line_number_width + 10 + 3 * State.char_width(decorated) + 1
      click = fn row -> State.click_to_cursor(decorated, {x, (row - 0.5) * line_height + 4}) end

      # Rows 4 and 5 are the filler between line 2 (row 3) and line 3 (row 6).
      assert click.(3) == {2, 4}
      assert click.(4) == {2, 4}
      assert click.(5) == {3, 4}
      assert click.(6) == {3, 4}
      # Above the first line and below the last.
      assert click.(1) == {1, 4}
      assert click.(10) == {6, 4}
      assert click.(15) == {6, 4}
    end
  end

  describe "the drawing" do
    test "a run of filler is one flat rectangle with no line numbers beside it" do
      decorated = decorate(state(@lines), @decorations)
      graph = Renderer.initial_render(Graph.build(), decorated)
      line_height = State.line_height(decorated)

      for {row, rows} <- [{1, 1}, {4, 2}, {10, 1}] do
        assert [%{data: {_width, height}} = band] = Graph.get(graph, {:decoration_filler, row})
        assert height == rows * line_height
        assert translate(band) == {0, Renderer.row_top(decorated, row)}
      end

      assert Graph.get(graph, {:decoration_filler, 5}) == []

      numbers =
        for row <- 1..10, [%{data: text}] = Graph.get(graph, {:line_number, row}), do: text

      assert numbers == ["", "1", "2", "", "", "3", "4", "5", "6", ""]
    end

    test "decorated lines get a full-width background and a mark" do
      decorated = decorate(state(@lines), @decorations)
      graph = Renderer.initial_render(Graph.build(), decorated)

      assert [%{data: {width, _height}} = added] = Graph.get(graph, {:decoration_bg, 6})
      assert width >= decorated.scroll.viewport_width
      assert translate(added) == {0, 5 * State.line_height(decorated) + 4}
      assert [_changed] = Graph.get(graph, {:decoration_bg, 8})
      assert Graph.get(graph, {:decoration_bg, 7}) == []

      assert [%{data: "+"}] = Graph.get(graph, {:decoration_mark, 3})
      assert [%{data: "~"}] = Graph.get(graph, {:decoration_mark, 5})
      assert Graph.get(graph, {:decoration_mark, 4}) == []
    end

    test "only rows in the render window become primitives" do
      tall = Enum.map(1..2_000, &"line #{&1}")

      decorated =
        state(tall, viewport_buffer_lines: 5)
        |> decorate(%{
          fill: Map.new(1..2_000//2, &{&1, 1}),
          line_bg: Map.new(1..2_000, &{&1, :any}),
          ranges: Map.new(1..2_000, &{&1, [{0, 2, :any}]}),
          marks: Map.new(1..2_000, &{&1, "+"})
        })

      graph = Renderer.initial_render(Graph.build(), decorated)
      assert map_size(graph.primitives) < 250
    end

    test "kinds are the host's: each drawn in its own style, an unknown one in grey" do
      styles = %{
        fresh: %{bg: {1, 2, 3, 4}, strong: {5, 6, 7, 8}},
        half: %{bg: {9, 9, 9}},
        filler_bg: {11, 12, 13},
        mark: {21, 22, 23}
      }

      decorated =
        state(@lines, decoration_styles: styles)
        |> decorate(%{
          fill: %{1 => 1},
          line_bg: %{1 => :fresh, 2 => :unheard_of},
          ranges: %{1 => [{0, 3, :fresh}], 3 => [{0, 3, :half}]},
          marks: %{1 => "*"}
        })

      graph = Renderer.initial_render(Graph.build(), decorated)

      fill = fn id ->
        graph |> Graph.get(id) |> hd() |> Map.fetch!(:styles) |> Map.fetch!(:fill)
      end

      assert fill.({:decoration_bg, 2}) == {:color, {:color_rgba, {1, 2, 3, 4}}}
      assert fill.({:decoration_range, 1, 0, 0}) == {:color, {:color_rgba, {5, 6, 7, 8}}}
      assert fill.({:decoration_filler, 1}) == {:color, {:color_rgba, {11, 12, 13, 255}}}
      assert fill.({:decoration_mark, 1}) == {:color, {:color_rgba, {21, 22, 23, 255}}}

      neutral = State.decoration_style(state(@lines), :anything)
      assert fill.({:decoration_bg, 3}) == {:color, {:color_rgba, neutral.bg}}
      assert fill.({:decoration_range, 3, 0, 0}) == {:color, {:color_rgba, neutral.strong}}
    end

    test "the mark column exists only with decorations, and the numbers stay put" do
      plain = state(@lines)
      # Present even when nothing is marked, so it does not come with a mark.
      decorated = decorate(plain, %{})
      column = State.mark_column_width(decorated)

      assert State.mark_column_width(plain) == 0
      assert column > 0
      assert decorated.line_number_width == plain.line_number_width + column
      assert decorated.scroll.viewport_width == plain.scroll.viewport_width - column

      number_x = fn state ->
        [number] = Renderer.initial_render(Graph.build(), state) |> Graph.get({:line_number, 1})
        number |> translate() |> elem(0)
      end

      assert number_x.(decorated) == number_x.(plain)

      # An edit works the width out again: the column is still counted.
      assert Reducer.update_scroll_content_size(decorated).line_number_width ==
               decorated.line_number_width

      assert State.mark_column_width(%{decorated | show_line_numbers: false}) == 0
    end

    test "a selection past a fold's end lights its summary, never the filler" do
      folded =
        %{(decorate(state(@lines), @decorations) |> fold(2)) | selection: {{1, 1}, {6, 5}}}

      graph = Renderer.initial_render(Graph.build(), folded)
      for row <- 2..7, do: assert([_] = Graph.get(graph, {:selection_highlight, row}))
      for row <- [1, 8], do: assert(Graph.get(graph, {:selection_highlight, row}) == [])
    end

    test "selection and search rectangles follow their text past the filler" do
      decorated =
        %{
          decorate(state(@lines), @decorations)
          | selection: {{3, 5}, {4, 3}},
            search_matches: [{5, 1, "end"}],
            search_current_index: 0
        }

      graph = Renderer.initial_render(Graph.build(), decorated)
      line_height = State.line_height(decorated)

      # Line 3 is row 6, line 4 row 7, line 5 row 8. Nothing on filler rows.
      assert [_] = Graph.get(graph, {:selection_highlight, 6})
      assert [_] = Graph.get(graph, {:selection_highlight, 7})
      for row <- [4, 5], do: assert(Graph.get(graph, {:selection_highlight, row}) == [])

      assert [match] = Graph.get(graph, {:search_match, 0})
      assert translate(match) == {10, 7 * line_height + 4 + 2}

      assert [guide] = Graph.get(graph, :current_line_highlight)
      assert {0, _} = translate(guide)
    end

    test "the current-line highlight sits on the caret's row, below the filler" do
      decorated = %{decorate(state(@lines), @decorations) | cursor: {3, 1}}
      graph = Renderer.initial_render(Graph.build(), decorated)
      [guide] = Graph.get(graph, :current_line_highlight)
      assert translate(guide) == {0, 5 * State.line_height(decorated) + 4}
    end

    test "a line background covers every wrapped row of its line" do
      lines = ["one", "alpha beta gamma delta epsilon zeta", "three"]

      wrapped =
        state(lines,
          wrap_mode: :word,
          show_line_numbers: false,
          frame: Frame.new(%{pin: {0, 0}, size: {260, 300}})
        )
        |> decorate(%{fill: %{2 => 2}, line_bg: %{2 => :changed}})

      graph = Renderer.initial_render(Graph.build(), wrapped)
      assert [_] = Graph.get(graph, {:decoration_bg, 4})
      assert [_] = Graph.get(graph, {:decoration_bg, 5})
      assert Graph.get(graph, {:decoration_bg, 6}) == []
      assert [_] = Graph.get(graph, {:decoration_filler, 2})
    end

    test "a range is placed where a search match over the same text is: with a tab" do
      lines = ["x", "\tfoo\tbar baz"]

      decorated =
        %{
          decorate(state(lines, show_line_numbers: false), %{
            fill: %{2 => 1},
            ranges: %{2 => [{5, 8, :added}]}
          })
          | search_matches: [{2, 6, "bar"}],
            search_current_index: nil
        }

      graph = Renderer.initial_render(Graph.build(), decorated)
      [range] = Graph.get(graph, {:decoration_range, 2, 0, 0})
      [match] = Graph.get(graph, {:search_match, 0})

      {range_x, range_y} = translate(range)
      {match_x, match_y} = translate(match)
      assert range_x == match_x
      assert match_y - range_y == 2
      assert range.data == match.data

      # Two tab stops of four columns precede "bar".
      assert_in_delta range_x, 10 + State.string_width(decorated, "12345678"), 0.01
      {width, _height} = range.data
      assert_in_delta width, State.string_width(decorated, "bar"), 0.01
    end

    test "a range the wrap breaks is drawn row by row" do
      lines = ["one", "alpha beta gamma delta epsilon zeta", "three"]

      wrapped =
        state(lines,
          wrap_mode: :word,
          show_line_numbers: false,
          frame: Frame.new(%{pin: {0, 0}, size: {260, 300}})
        )
        # "delta epsilon": graphemes 17..30 of line 2.
        |> decorate(%{fill: %{2 => 2}, ranges: %{2 => [{17, 30, :changed}]}})

      graph = Renderer.initial_render(Graph.build(), wrapped)
      [first] = Graph.get(graph, {:decoration_range, 2, 0, 0})
      [second] = Graph.get(graph, {:decoration_range, 2, 0, 1})

      {first_x, first_y} = translate(first)
      {second_x, second_y} = translate(second)

      assert_in_delta first_x, 10 + State.string_width(wrapped, "alpha beta gamma "), 0.01
      assert first_y == Renderer.row_top(wrapped, 4)
      assert second_x == 10
      assert second_y == Renderer.row_top(wrapped, 5)
      assert_in_delta elem(second.data, 0), State.string_width(wrapped, "epsilon"), 0.01
    end

    test "changing only backgrounds leaves the projection cache alone" do
      decorated = decorate(state(@lines), @decorations)
      key = decorated.display_cache_key

      recoloured =
        decorate(decorated, %{@decorations | line_bg: %{4 => :removed}, marks: %{4 => "-"}})

      assert recoloured.display_cache_key == key

      graph = Renderer.initial_render(Graph.build(), decorated)
      updated = Renderer.update_render(graph, decorated, recoloured)
      assert Graph.get(updated, {:decoration_bg, 6}) == []
      assert [_] = Graph.get(updated, {:decoration_bg, 7})
      assert [%{data: "-"}] = Graph.get(updated, {:decoration_mark, 4})
    end
  end

  describe "stale decorations" do
    test "a line inserted above moves everything below it down" do
      new_lines = ["defmodule A do", "  # new" | tl(@lines)]

      shifted =
        Decorations.shift_after_edit(Decorations.new(@decorations), @lines, new_lines)

      assert shifted.fill == %{1 => 1, 4 => 2, 8 => 1}
      assert shifted.line_bg == %{4 => :added, 6 => :changed}
      assert shifted.marks == %{4 => "+", 6 => "~"}
      assert shifted.ranges == %{6 => [{0, 2, :changed}]}
      assert shifted.line_count == 7
    end

    test "a line removed above moves everything below it up" do
      new_lines = List.delete_at(@lines, 1)

      shifted =
        Decorations.shift_after_edit(Decorations.new(@decorations), @lines, new_lines)

      assert shifted.fill == %{1 => 1, 2 => 2, 6 => 1}
      assert shifted.line_bg == %{2 => :added, 4 => :changed}
    end

    test "typing in a decorated line keeps its background and drops its ranges" do
      new_lines = List.replace_at(@lines, 4, "end # x")

      shifted =
        Decorations.shift_after_edit(Decorations.new(@decorations), @lines, new_lines)

      assert shifted.line_bg == %{3 => :added, 5 => :changed}
      assert shifted.ranges == %{}
      assert shifted.fill == @decorations.fill
    end

    test "a payload for another line count is not current" do
      deco = Decorations.new(@decorations)
      assert Decorations.fits?(deco, @lines)
      refute Decorations.fits?(deco, ["extra" | @lines])
    end

    test "a payload with a part missing crashes; nil is no decorations" do
      assert Decorations.new(nil) == nil

      assert_raise FunctionClauseError, fn ->
        Decorations.new(Map.delete(@decorations, :line_count))
      end
    end

    test "typing on a line keeps the filler above it" do
      new_lines = List.replace_at(@lines, 2, "    :okay")
      shifted = Decorations.shift_after_edit(Decorations.new(@decorations), @lines, new_lines)
      assert shifted.fill == @decorations.fill
      assert shifted.line_bg == @decorations.line_bg
    end

    test "Enter in the middle of a line keeps its filler, background and mark" do
      new_lines = List.replace_at(@lines, 2, "    ") |> List.insert_at(3, ":ok")
      shifted = Decorations.shift_after_edit(Decorations.new(@decorations), @lines, new_lines)
      assert shifted.fill == %{1 => 1, 3 => 2, 8 => 1}
      assert shifted.line_bg == %{3 => :added, 6 => :changed}
      assert shifted.marks == %{3 => "+", 6 => "~"}
    end

    test "deleting decorated lines takes their colours and keeps the filler above" do
      deco = Decorations.new(payload(%{@decorations | fill: %{3 => 2, 5 => 1}}))
      # Lines 3 and 4 go.
      new_lines = Enum.take(@lines, 2) ++ Enum.drop(@lines, 4)
      shifted = Decorations.shift_after_edit(deco, @lines, new_lines)
      # The filler above line 3 meets the filler above line 5, now line 3.
      assert shifted.fill == %{3 => 3}
      assert shifted.line_bg == %{3 => :changed}
      assert shifted.marks == %{3 => "~"}
      assert shifted.line_count == 4
    end

    test "an edit of more than 200 lines drops them" do
      deco = Decorations.new(@decorations)
      paste = fn count -> Enum.map(1..count, &"p#{&1}") ++ @lines end
      assert %{line_count: 206} = Decorations.shift_after_edit(deco, @lines, paste.(200))
      assert Decorations.shift_after_edit(deco, @lines, paste.(201)) == nil
    end

    test "the rows of the text below an insertion do not move on screen" do
      decorated = decorate(state(@lines), @decorations)
      {tail_row, _} = Renderer.source_to_display_cursor(decorated, {6, 1})

      new_lines = ["defmodule A do", "  # new" | tl(@lines)]

      shifted =
        %{
          decorated
          | lines: new_lines,
            decorations: Decorations.shift_after_edit(decorated.decorations, @lines, new_lines)
        }
        |> Renderer.prepare_display_cache()

      # One more line, so "tail" is one row lower — and exactly one: the two
      # filler rows before ":ok" are still directly above ":ok".
      assert Renderer.source_to_display_cursor(shifted, {7, 1}) == {tail_row + 1, 1}

      assert Enum.slice(shifted.display_line_mapping, 4, 3) ==
               [{4, :filler}, {4, :filler}, {4, :first}]
    end
  end

  describe "collapsed lines" do
    @many for n <- 1..20, do: "line #{n}"

    # Lines 4 to 13 are one row; two blank rows face something before line 15.
    defp collapsed(extra \\ []) do
      state(@many, extra)
      |> decorate(%{collapsed: %{4 => %{count: 10, label: "… 10 lines"}}, fill: %{15 => 2}})
    end

    test "a run is one row, which stands for every line in it" do
      state = collapsed()
      assert Renderer.display_row_count(state) == 20 - 10 + 1 + 2
      assert Enum.at(state.display_lines, 3) == "… 10 lines"
      assert Renderer.row_kind(state, 4) == :collapsed
      assert Renderer.source_to_display_cursor(state, {3, 2}) == {3, 2}

      for line <- [4, 9, 13],
          do: assert(Renderer.source_to_display_cursor(state, {line, 3}) == {4, 1})

      assert Renderer.source_to_display_cursor(state, {14, 2}) == {5, 2}
      assert Renderer.source_to_display_cursor(state, {15, 1}) == {8, 1}
      assert Renderer.collapsed_line(state, 4) == 4
      assert Renderer.collapsed_line(state, 5) == nil
      assert Decorations.hidden?(state.decorations, 13)
      refute Decorations.hidden?(state.decorations, 14)
    end

    test "the content is as high as its rows" do
      shorter = collapsed().scroll.content_height
      whole = decorate(state(@many), %{fill: %{15 => 2}}).scroll.content_height
      assert whole - shorter == 9 * State.line_height(state(@many))
    end

    test "Up and Down step over it, and out of it" do
      state = %{collapsed(input_mode: :store_backed) | cursor: {3, 2}}
      down = Reducer.input_to_buffer_action(state, {:key, {:key_down, 1, []}})
      assert {:display_move, {{14, 2}, _}, {:set_cursor, {14, 2}}} = down

      state = %{state | cursor: {14, 2}}
      up = Reducer.input_to_buffer_action(state, {:key, {:key_up, 1, []}})
      assert {:display_move, {{3, 2}, _}, {:set_cursor, {3, 2}}} = up

      state = %{state | cursor: {8, 1}}
      down = Reducer.input_to_buffer_action(state, {:key, {:key_down, 1, []}})
      assert {:display_move, {{14, 1}, _}, {:set_cursor, {14, 1}}} = down
    end

    test "is drawn as a band with its label, without a number" do
      state =
        put_in(collapsed().decoration_styles, %{
          collapsed_bg: {1, 2, 3},
          collapsed_text: {4, 5, 6}
        })

      drawn = Renderer.initial_render(Graph.build(), state)
      [band] = Graph.get(drawn, {:decoration_collapsed, 4})
      assert band.styles.fill == {:color, {:color_rgba, {1, 2, 3, 255}}}
      [label] = Graph.get(drawn, {:text_line, 4})
      assert label.data == "… 10 lines"
      assert label.styles.fill == {:color, {:color_rgba, {4, 5, 6, 255}}}
      [number] = Graph.get(drawn, {:line_number, 4})
      assert number.data == ""
      assert [%{data: "14"}] = Graph.get(drawn, {:line_number, 5})
    end

    test "a selection across it lights it" do
      state = %{collapsed() | selection: {{2, 1}, {15, 2}}}
      drawn = Renderer.initial_render(Graph.build(), state)
      assert [_] = Graph.get(drawn, {:selection_highlight, 4})
      state = %{state | selection: {{14, 1}, {15, 2}}}
      drawn = Renderer.initial_render(Graph.build(), state)
      assert [] = Graph.get(drawn, {:selection_highlight, 4})
    end

    test "the view that is kept is counted in lines" do
      state = collapsed()
      line_height = State.line_height(state)
      scrolled = put_in(state.scroll.offset_y, 4 * line_height)
      assert Reducer.stored_view(scrolled).offset_y == 13 * line_height
    end

    test "moves with an edit above, stays for one below, and opens for one inside" do
      decorations = collapsed().decorations
      runs = &Decorations.shift_after_edit(decorations, @many, &1).collapsed
      run = %{count: 10, label: "… 10 lines"}
      assert runs.(["new" | @many]) == %{5 => run}
      assert runs.(tl(@many)) == %{3 => run}
      assert runs.(List.insert_at(@many, 16, "new")) == %{4 => run}
      assert runs.(List.insert_at(@many, 7, "new")) == %{}
      assert runs.(List.replace_at(@many, 7, "new")) == %{}
      assert runs.(List.replace_at(@many, 2, "new")) == %{4 => run}
    end
  end
end
