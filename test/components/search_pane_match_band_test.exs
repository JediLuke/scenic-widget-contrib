defmodule ScenicWidgets.SearchPaneMatchBandTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.SearchPane.{Renderizer, State}

  # Quillex B-372: the band that marks a match was placed at the match's
  # grapheme offset times a cell width, but a BOM or a zero-width space is a
  # grapheme that draws nothing. Every one before the match slid the band a
  # cell to the right: `zero​width​spaces` was drawn as `s[paces ]`.

  @cw 13 * 0.6

  test "a match after zero-width characters is marked where it is drawn" do
    band = band_and_text("zero​width​spaces be here", "spaces")

    # "7  zerowidth" draws 12 cells: the two U+200B take none.
    assert_in_delta band.x, band.text_x + 12 * @cw, 0.01
    assert_in_delta band.width, 6 * @cw, 0.01
  end

  test "a match after a BOM starts in the first cell after the gutter" do
    band = band_and_text("﻿zqxtok first", "zqxtok")

    assert_in_delta band.x, band.text_x + 3 * @cw, 0.01
    assert_in_delta band.width, 6 * @cw, 0.01
  end

  # Quillex B-380: a ZWJ family is one grapheme but three boxes, 👍🏽 two.
  test "a match holding a ZWJ emoji is banded as wide as it is drawn" do
    band = band_and_text("x 👨‍👩‍👧 tail zqzwj", "👨‍👩‍👧 tail")

    assert_in_delta band.x, band.text_x + 5 * @cw, 0.01
    assert_in_delta band.width, 8 * @cw, 0.01
  end

  test "a match after a skin-toned emoji starts where it is drawn" do
    band = band_and_text("👍🏽 zqtok", "zqtok")

    assert_in_delta band.x, band.text_x + 6 * @cw, 0.01
  end

  test "a match with nothing zero-wide before it is where it always was" do
    band = band_and_text("second zqxtok", "zqxtok")

    assert_in_delta band.x, band.text_x + 10 * @cw, 0.01
  end

  # Quillex B-376: the row's clip measured graphemes too, so each zero-width
  # character took a cell of the row's room: the row was cut short, and a
  # match it had room for was pulled forward behind a "…".
  test "a row with zero-width characters is clipped where the same visible text is" do
    plain = "ab zqclip tail words to fill the row out past the edge"

    zero_wide =
      "ab" <> String.duplicate("​", 30) <> " zqclip tail words to fill the row out past the edge"

    matches =
      for {text, line} <- [{zero_wide, 1}, {plain, 2}] do
        [before, _] = String.split(text, "zqclip", parts: 2)
        start = String.length(before)
        %{line: line, col: start + 1, text: text, match_start: start, match_len: 6}
      end

    state =
      State.new(%{
        frame: Widgex.Frame.new(pin: {0, 0}, size: {360, 700}),
        model: %{
          status: {:done, 1, 2, 2},
          total_matches: 2,
          files: [%{path: "/p/a.txt", label: "a.txt", matches: matches}]
        }
      })

    drawn =
      state
      |> Renderizer.render()
      |> Scenic.Graph.reduce(%{}, fn
        %{module: Scenic.Primitive.Text, data: "1  " <> rest}, acc -> Map.put(acc, 1, rest)
        %{module: Scenic.Primitive.Text, data: "2  " <> rest}, acc -> Map.put(acc, 2, rest)
        _p, acc -> acc
      end)

    assert String.ends_with?(drawn[2], "…")
    assert String.replace(drawn[1], "​", "") == drawn[2]
  end

  defp band_and_text(text, token) do
    [before, _] = String.split(text, token, parts: 2)

    match = %{
      line: 7,
      col: String.length(before) + 1,
      text: text,
      match_start: String.length(before),
      match_len: String.length(token)
    }

    state =
      State.new(%{
        frame: Widgex.Frame.new(pin: {0, 0}, size: {900, 700}),
        model: %{
          status: {:done, 1, 1, 1},
          total_matches: 1,
          files: [%{path: "/p/a.txt", label: "a.txt", matches: [match]}]
        }
      })

    graph = Renderizer.render(state)
    highlight = state.theme.match_highlight

    [{width, x}] =
      Scenic.Graph.reduce(graph, [], fn
        %{module: Scenic.Primitive.Rectangle, data: {w, _h}, styles: %{fill: {:color, fill}}} = p,
        acc ->
          if fill == to_rgba(highlight),
            do: [{w, elem(p.transforms.translate, 0)} | acc],
            else: acc

        _p, acc ->
          acc
      end)

    [text_x] =
      Scenic.Graph.reduce(graph, [], fn
        %{module: Scenic.Primitive.Text, data: "7  " <> _} = p, acc ->
          [elem(p.transforms.translate, 0) | acc]

        _p, acc ->
          acc
      end)

    %{x: x, width: width, text_x: text_x}
  end

  defp to_rgba({r, g, b}), do: {:color_rgba, {r, g, b, 0xFF}}
end
