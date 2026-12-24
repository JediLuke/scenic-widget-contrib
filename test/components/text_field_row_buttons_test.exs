defmodule ScenicWidgets.TextField.RowButtonsTest do
  # Buttons that float over runs of rows.
  use ExUnit.Case, async: false

  alias ScenicWidgets.TextField.{RowButtons, State}
  alias Widgex.Frame

  @styles %{
    labels: %{stage: {"Stage", "+"}, discard: {"Discard", "x"}, unstage: {"Unstage", "-"}},
    tags: %{staged: "Staged"},
    background: :black,
    hover: :grey,
    text: :white,
    kinds: %{added: :green, staged: :blue}
  }

  defp mark(row, rows, extra \\ %{}),
    do:
      Map.merge(
        %{row: row, rows: rows, kind: :added, value: row, actions: [:stage, :discard]},
        extra
      )

  defp field(marks, opts \\ []) do
    state =
      State.new(%{
        frame: Frame.new(pin: {0, 0}, size: {Keyword.get(opts, :width, 800), 200}),
        initial_text: Enum.map_join(1..100, "\n", &"line #{&1}"),
        mode: :multi_line,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        },
        button_styles: @styles
      })

    scroll = %{state.scroll | offset_y: Keyword.get(opts, :offset, 0)}
    %{state | scroll: scroll, buttons: marks && %{rows: 100, marks: marks}}
  end

  defp rows_down(state) do
    height = State.line_height(state)
    for placed <- RowButtons.placed(state), do: {placed.key, round(placed.y / height)}
  end

  test "they are on the row above what they are for" do
    assert rows_down(field([mark(5, 2)])) == [{5, 3}]
  end

  test "and on its first where there is none above, or another run ends there" do
    assert rows_down(field([mark(1, 2), mark(3, 1), mark(5, 1)])) == [{1, 0}, {3, 2}, {5, 3}]
  end

  test "they stay in sight while any of the run is, and go with it" do
    height = State.line_height(field(nil))
    assert [%{y: y}] = RowButtons.placed(field([mark(1, 10)], offset: 6 * height))
    assert y == 0
    assert RowButtons.placed(field([mark(1, 10)], offset: 12 * height)) == []
    assert RowButtons.placed(field([mark(90, 1)])) == []
  end

  test "a run without any has none, and nothing marked is nothing" do
    assert RowButtons.placed(field([mark(5, 1, %{actions: []})])) == []
    assert RowButtons.placed(field(nil)) == []
    assert RowButtons.at(field(nil), {1, 1}) == nil
  end

  test "each is found where it is drawn, by the mark's key" do
    state = field([mark(5, 2, %{key: :five})])
    [%{y: y, buttons: [stage, discard]}] = RowButtons.placed(state)
    assert {stage.label, discard.label} == {"Stage", "Discard"}
    assert stage.x + stage.width < discard.x
    assert discard.x + discard.width < 800
    assert RowButtons.at(state, {stage.x + 2, y + 2}) == {:stage, :five}
    assert RowButtons.at(state, {discard.x + 2, y + 2}) == {:discard, :five}
    assert RowButtons.at(state, {stage.x - 20, y + 2}) == nil
    assert RowButtons.at(state, {stage.x + 2, y - 2}) == nil
  end

  test "a kind can have a word before its buttons" do
    staged = mark(5, 1, %{kind: :staged, actions: [:unstage]})

    assert [%{tag: %{label: "Staged", x: x}, buttons: [button]}] =
             RowButtons.placed(field([staged]))

    assert x < button.x
    assert RowButtons.at(field([staged]), {x + 2, 80}) == nil
  end

  test "in a narrow view they are short, and the word is left out" do
    staged = mark(5, 1, %{kind: :staged, actions: [:unstage]})

    assert [%{tag: nil, buttons: [%{label: "-"}]}, %{buttons: [%{label: "+"}, %{label: "x"}]}] =
             RowButtons.placed(field([staged, mark(8, 1)], width: 160))
  end
end
