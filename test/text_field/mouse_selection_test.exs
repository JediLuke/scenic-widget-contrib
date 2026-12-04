defmodule ScenicWidgets.TextField.MouseSelectionTest do
  @moduledoc """
  Selecting with the mouse in a direct-mode field.

  A store-backed field (Quillex's buffer) has had drag and double-click
  selection for a long time; a direct-mode field (every field TodoMe draws)
  had neither: a press put the caret and dropped any selection, a drag moved
  nothing, and a double-click selected no word, so Ctrl+C copied nothing
  (TodoMe T-19, old B-118). A press now anchors a selection that a held
  drag extends, and a second press on the same place within the
  double-click time selects the word under it.
  """
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(text, opts \\ []) do
    state =
      State.new(%{
        id: :field,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, 200}}),
        initial_text: text,
        mode: Keyword.get(opts, :mode, :single_line),
        input_mode: :direct,
        focused: Keyword.get(opts, :focused, true),
        font: %{name: :ibm_plex_mono, size: 16, path: @font_path}
      })

    %{state | focus_time: nil}
  end

  defp press(state, pos), do: input(state, {:cursor_button, {:btn_left, 1, [], pos}})
  defp release(state, pos), do: input(state, {:cursor_button, {:btn_left, 0, [], pos}})
  defp shift_press(state, pos), do: input(state, {:cursor_button, {:btn_left, 1, [:shift], pos}})
  defp shift_release(state, pos), do: input(state, {:cursor_button, {:btn_left, 0, [:shift], pos}})
  defp shift_click(state, pos), do: state |> shift_press(pos) |> shift_release(pos)
  defp move(state, pos), do: input(state, {:cursor_pos, pos})

  defp input(state, event) do
    case Reducer.process_input(state, event) do
      {:noop, state} -> state
      {:event, _event, state} -> state
    end
  end

  defp copy(state) do
    case Reducer.process_input(state, {:key, {:key_c, 1, [:ctrl]}}) do
      {:event, {:clipboard_copy, :field, text}, _} -> text
      {:noop, _} -> nil
    end
  end

  # The point over a source column on the first row.
  defp at(state, col) do
    x = Enum.find(0..400, &(State.click_to_cursor(state, {&1, 10}) == {1, col}))
    assert x, "no x lands on column #{col}"
    {x, 10}
  end

  describe "a drag" do
    test "selects from the press to the pointer, and the next character replaces it" do
      state = field("Plan the cobalt expedition")
      state = state |> press(at(state, 10)) |> move(at(state, 16))

      assert state.selection == {{1, 10}, {1, 16}}
      assert state.cursor == {1, 16}
      assert copy(state) == "cobalt"

      state = release(state, at(state, 16))
      assert state.selection == {{1, 10}, {1, 16}}

      assert {:event, {:text_changed, :field, "Plan the X expedition"}, _} =
               Reducer.process_input(state, {:codepoint, {"X", []}})
    end

    test "right to left selects the same span" do
      state = field("Plan the cobalt expedition")
      state = state |> press(at(state, 16)) |> move(at(state, 10))
      assert copy(state) == "cobalt"
    end

    test "starts from the press that focuses the field" do
      state = field("Plan the cobalt expedition", focused: false)
      state = state |> press(at(state, 1)) |> move(at(state, 5))
      assert state.focused
      assert copy(state) == "Plan"
    end

    test "ends with the release: moving afterwards selects nothing more" do
      state = field("Plan the cobalt expedition")

      state =
        state |> press(at(state, 1)) |> move(at(state, 5)) |> release(at(state, 5))

      assert move(state, at(state, 16)).selection == {{1, 1}, {1, 5}}
    end
  end

  describe "a press" do
    test "without a drag puts the caret and selects nothing" do
      state = field("Plan the cobalt expedition")
      state = state |> press(at(state, 10)) |> release(at(state, 10))
      assert {state.cursor, state.selection} == {{1, 10}, nil}
    end

    test "drops a selection already there" do
      state = field("Plan the cobalt expedition")
      state = state |> press(at(state, 1)) |> move(at(state, 5)) |> release(at(state, 5))
      state = state |> press(at(state, 20)) |> release(at(state, 20))
      assert {state.cursor, state.selection} == {{1, 20}, nil}
    end

    test "with the pointer moving and no button held selects nothing" do
      state = field("Plan the cobalt expedition")
      state = move(state, at(state, 12))
      assert state.selection == nil
    end
  end

  describe "a double-click" do
    test "selects the word under it" do
      state = field("Plan the cobalt expedition")
      pos = at(state, 12)
      state = state |> press(pos) |> release(pos) |> press(pos) |> release(pos)
      assert copy(state) == "cobalt"
    end

    test "in a multi-line field selects the word on its own line" do
      state = field("first line\nsecond line", mode: :multi_line)
      pos = at(state, 3)
      state = state |> press(pos) |> release(pos) |> press(pos) |> release(pos)
      assert copy(state) == "first"
    end

    # Merlinex M-577: an accented letter was a word break (ASCII-only \w),
    # so a double-click on the "c" of "Ünïcödé" selected "c".
    test "selects a whole word with accented letters, wherever it lands in it" do
      state = field("Ünïcödé — and a long title")

      for col <- [1, 2, 4, 7] do
        pos = at(state, col)
        clicked = state |> press(pos) |> release(pos) |> press(pos) |> release(pos)
        assert copy(clicked) == "Ünïcödé", "double-click on column #{col}"
      end
    end

    test "selects a word whose accent is a combining mark (decomposed form)" do
      word = "Cafe\u0301s"
      state = field("Les " <> word <> " ouverts")
      pos = at(state, 8)
      state = state |> press(pos) |> release(pos) |> press(pos) |> release(pos)
      assert copy(state) == word
    end

    # Merlinex M-583: an apostrophe was a word break, so a double-click on
    # the "d" of "don't" selected "don" and on its "t" selected "t". Between
    # two letters ' and ’ belong to the word (UAX #29 WB6/WB7).
    defp dclick_word(text, col) do
      state = field(text)
      pos = at(state, col)
      state |> press(pos) |> release(pos) |> press(pos) |> release(pos) |> copy()
    end

    test "selects a word with an apostrophe inside it, wherever it lands" do
      # "say don't x": don't is 5..9, the apostrophe 8.
      for col <- [5, 7, 8, 9] do
        assert dclick_word("say don't x", col) == "don't", "double-click on column #{col}"
      end

      assert dclick_word("Luke’s notes", 1) == "Luke’s"
      assert dclick_word("Luke’s notes", 6) == "Luke’s"
      assert dclick_word("à l'été", 3) == "l'été"
      assert dclick_word("à l'été", 7) == "l'été"
    end

    test "leaves a quote at the start or end of a word out of it" do
      # "say 'quoted' x": quoted is 6..11.
      assert dclick_word("say 'quoted' x", 6) == "quoted"
      assert dclick_word("say 'quoted' x", 11) == "quoted"
      assert dclick_word("the dogs' bones", 6) == "dogs"
      assert dclick_word("it '' x", 4) == nil
    end
  end

  describe "a double-click and drag (Merlinex M-530)" do
    # "A small fixture for QA. Start at the top": small is 3..7, fixture
    # 9..15, for 17..19, QA 21..22, Start 25..29.
    defp double_press(state, pos), do: state |> press(pos) |> release(pos) |> press(pos)

    test "extends the selection by whole words to the word under the pointer" do
      state = field("A small fixture for QA. Start at the top")
      state = state |> double_press(at(state, 5)) |> move(at(state, 18))
      assert copy(state) == "small fixture for"

      state = state |> move(at(state, 22)) |> release(at(state, 22))
      assert copy(state) == "small fixture for QA"
    end

    test "backwards extends from the word's end to the start of the word under the pointer" do
      state = field("A small fixture for QA. Start at the top")
      state = state |> double_press(at(state, 18)) |> move(at(state, 11)) |> release(at(state, 11))
      assert copy(state) == "fixture for"
      assert state.cursor == {1, 9}
    end

    test "back inside the double-clicked word selects just that word" do
      state = field("A small fixture for QA. Start at the top")
      pos = at(state, 11)
      state = state |> double_press(pos) |> move(at(state, 26)) |> move(at(state, 10))
      assert copy(state) == "fixture"
    end

    test "ends with the release: moving afterwards selects nothing more" do
      state = field("A small fixture for QA. Start at the top")
      state = state |> double_press(at(state, 5)) |> release(at(state, 5)) |> move(at(state, 18))
      assert copy(state) == "small"
    end

    test "a later plain press and drag selects by characters again" do
      state = field("A small fixture for QA. Start at the top")
      state = state |> double_press(at(state, 5)) |> release(at(state, 5))
      Process.sleep(450)
      state = state |> press(at(state, 11)) |> move(at(state, 18)) |> release(at(state, 18))
      assert copy(state) == "xture f"
    end

    test "starts from the whole accented word (Merlinex M-577)" do
      # "Ünïcödé — and a long title": Ünïcödé 1..7, and 11..13.
      state = field("Ünïcödé — and a long title")
      state = state |> double_press(at(state, 4)) |> move(at(state, 12)) |> release(at(state, 12))
      assert copy(state) == "Ünïcödé — and"
    end

    test "in a multi-line field extends by words onto the next line" do
      state = field("first line\nsecond line", mode: :multi_line)
      pos = at(state, 8)
      {x, y} = pos
      second = Enum.find(y..200, &match?({2, _}, State.click_to_cursor(state, {x, &1})))
      state = state |> double_press(pos) |> move({at(state, 3) |> elem(0), second})
      assert copy(state) == "line\nsecond"
    end
  end

  describe "a triple-click" do
    test "selects the whole line, not the word the double-click took (Merlinex M-528)" do
      state = field("Plan the cobalt expedition")
      pos = at(state, 12)

      state =
        state
        |> press(pos)
        |> release(pos)
        |> press(pos)
        |> release(pos)
        |> press(pos)
        |> release(pos)

      assert copy(state) == "Plan the cobalt expedition"
    end

    test "in a multi-line field selects its own line up to the newline" do
      state = field("first line\nsecond line", mode: :multi_line)
      pos = at(state, 3)

      state =
        state
        |> press(pos)
        |> release(pos)
        |> press(pos)
        |> release(pos)
        |> press(pos)
        |> release(pos)

      assert copy(state) == "first line"
    end

    test "a fourth press starts over with a caret" do
      state = field("Plan the cobalt expedition")
      pos = at(state, 12)

      state =
        Enum.reduce(1..4, state, fn _, state -> state |> press(pos) |> release(pos) end)

      assert state.selection == nil
    end

    test "a third press on another word in the double-click time is a plain caret there" do
      state = field("Plan the cobalt expedition")
      first = at(state, 12)
      other = at(state, 19)

      state =
        state
        |> press(first)
        |> release(first)
        |> press(first)
        |> release(first)
        |> press(other)
        |> release(other)

      assert state.selection == nil
      assert state.cursor == {1, 19}
    end

    test "after a double-click on whitespace, a third press there still selects the line" do
      state = field("Plan the   cobalt")
      pos = at(state, 10)

      state =
        state
        |> press(pos)
        |> release(pos)
        |> press(pos)
        |> release(pos)

      assert state.selection == nil

      state = state |> press(pos) |> release(pos)

      assert copy(state) == "Plan the   cobalt"
    end
  end

  describe "a Shift+click" do
    test "selects from the caret to the clicked point (Merlinex M-529)" do
      state = field("A small fixture for QA. Start at the top")
      state = state |> press(at(state, 3)) |> release(at(state, 3)) |> shift_click(at(state, 25))

      assert copy(state) == "small fixture for QA. "
      assert state.cursor == {1, 25}
    end

    test "backwards from the caret selects the same way" do
      state = field("A small fixture for QA. Start at the top")
      state = state |> press(at(state, 25)) |> release(at(state, 25)) |> shift_click(at(state, 3))

      assert copy(state) == "small fixture for QA. "
      assert state.cursor == {1, 3}
    end

    test "a second Shift+click moves the selection's far end and keeps its anchor" do
      state = field("A small fixture for QA. Start at the top")

      state =
        state
        |> press(at(state, 3))
        |> release(at(state, 3))
        |> shift_click(at(state, 25))
        |> shift_click(at(state, 8))

      assert copy(state) == "small"
    end

    test "extends a word a double-click selected from that word's start" do
      state = field("Plan the cobalt expedition")
      pos = at(state, 12)
      state = state |> press(pos) |> release(pos) |> press(pos) |> release(pos)
      assert copy(state) == "cobalt"

      state = shift_click(state, at(state, 27))
      assert copy(state) == "cobalt expedition"
    end

    test "the next character replaces what it selected" do
      state = field("A small fixture for QA. Start at the top")
      state = state |> press(at(state, 3)) |> release(at(state, 3)) |> shift_click(at(state, 25))
      state = input(state, {:codepoint, {"Z", []}})

      assert State.get_text(state) == "A ZStart at the top"
    end

    test "on the caret itself leaves a caret" do
      state = field("A small fixture")
      state = state |> press(at(state, 3)) |> release(at(state, 3)) |> shift_click(at(state, 3))

      assert state.selection == nil
      assert state.cursor == {1, 3}
    end

    test "on an unfocused field focuses it with a caret, as a plain press does" do
      state = field("A small fixture", focused: false)
      state = shift_click(state, at(state, 3))

      assert state.focused
      assert state.selection == nil
      assert state.cursor == {1, 3}
    end
  end
end
