defmodule ScenicWidgets.MenuBar.TextHelper do
  @moduledoc """
  Helper functions for text rendering with overflow handling.

  Provides utilities to truncate text with ellipsis when it exceeds
  a maximum width, using FontMetrics for accurate measurement.
  """

  alias Scenic.Assets.Static

  @default_font :roboto
  @default_font_size 16
  @ellipsis "..."

  @doc "The ellipsis the cuts put where letters were taken out."
  def ellipsis, do: @ellipsis

  @doc """
  Truncate text to fit within a maximum width, adding ellipsis if needed.

  ## Parameters
  - `text`: The text string to potentially truncate
  - `max_width`: Maximum width in pixels
  - `opts`: Optional keyword list
    - `:font` - Font to use (default: :roboto)
    - `:font_size` - Font size (default: 16)
    - `:ellipsis` - String to append when truncating (default: "...")

  ## Returns
  - `{:ok, text}` - Original text if it fits
  - `{:truncated, truncated_text}` - Truncated text with ellipsis
  - `{:error, reason}` - If font metrics can't be loaded

  ## Examples

      iex> truncate_text("Short", 100)
      {:ok, "Short"}

      iex> truncate_text("Very Long Text Here", 50, font_size: 16)
      {:truncated, "Very L..."}
  """
  def truncate_text(text, max_width, opts \\ []) do
    font = Keyword.get(opts, :font, @default_font)
    font_size = Keyword.get(opts, :font_size, @default_font_size)
    ellipsis = Keyword.get(opts, :ellipsis, @ellipsis)

    case Static.meta(font) do
      {:ok, {Static.Font, fm}} ->
        text_width = FontMetrics.width(text, font_size, fm)

        if text_width <= max_width do
          {:ok, text}
        else
          # Text needs truncation
          truncate_to_width(text, max_width, ellipsis, font_size, fm)
        end

      error ->
        # Can't load font metrics, return original text
        {:error, {:font_metrics_unavailable, error}}
    end
  end

  @doc """
  Like `truncate_text/3`, but the letters go from the middle of `text`, so
  both its start and its end stay readable: two names that start alike
  (`garden-shed-…-part-1`, `…-part-2`) are told apart by how they end
  (Merlinex M-702 item 4, F-608). Two fifths of the letters kept are from the
  start, three fifths from the end, as Merlinex's own middle cut. Whitespace
  beside the ellipsis is trimmed. Takes the same options.

      iex> truncate_middle("Short", 100)
      {:ok, "Short"}
  """
  def truncate_middle(text, max_width, opts \\ []) do
    ellipsis = Keyword.get(opts, :ellipsis, @ellipsis)

    case middle_ends(text, max_width, opts) do
      {:ok, text} -> {:ok, text}
      {:truncated, {start, ending}} -> {:truncated, start <> ellipsis <> ending}
    end
  end

  @doc """
  The two ends `truncate_middle/3` keeps of a `text` too wide for
  `max_width`: `{:truncated, {start, ending}}`, which it joins with the
  ellipsis, or `{:ok, text}` when it fits. For a caller that compares the
  ends with other names: splitting the cut text at its ellipsis would split at
  an ellipsis the name already held (Merlinex M-740). Takes the same options.

      iex> middle_ends("Short", 100)
      {:ok, "Short"}
  """
  def middle_ends(text, max_width, opts \\ []) do
    font = Keyword.get(opts, :font, @default_font)
    font_size = Keyword.get(opts, :font_size, @default_font_size)
    ellipsis = Keyword.get(opts, :ellipsis, @ellipsis)
    {:ok, {Static.Font, fm}} = Static.meta(font)

    if FontMetrics.width(text, font_size, fm) <= max_width do
      {:ok, text}
    else
      letters = String.graphemes(text)

      ends = fn kept ->
        head = div(kept * 2, 5)
        start = letters |> Enum.take(head) |> Enum.join() |> String.trim_trailing()
        ending = letters |> Enum.take(head - kept) |> Enum.join() |> String.trim_leading()
        {start, ending}
      end

      fits? = fn kept ->
        {start, ending} = ends.(kept)
        FontMetrics.width(start <> ellipsis <> ending, font_size, fm) <= max_width
      end

      {:truncated, ends.(most_letters_that_fit(fits?, 0, length(letters) - 1))}
    end
  end

  @doc """
  Like `truncate_middle/3`, but keeps the letters around grapheme `at` (two
  fifths of them before it, three fifths from it on), with an ellipsis at each
  end that was cut: two names alike at both ends that part in the middle
  (`…-phase-ONE-of-…`, `…-phase-TWO-of-…`) show where they part (Merlinex
  M-702 item 6, F-619). Whitespace beside an ellipsis is trimmed. Takes the
  same options.

      iex> truncate_around("Short", 100, 2)
      {:ok, "Short"}
  """
  def truncate_around(text, max_width, at, opts \\ []) do
    font = Keyword.get(opts, :font, @default_font)
    font_size = Keyword.get(opts, :font_size, @default_font_size)
    ellipsis = Keyword.get(opts, :ellipsis, @ellipsis)
    {:ok, {Static.Font, fm}} = Static.meta(font)

    if FontMetrics.width(text, font_size, fm) <= max_width do
      {:ok, text}
    else
      letters = String.graphemes(text)
      count = length(letters)

      clipped = fn kept ->
        first = (at - div(kept * 2, 5)) |> min(count - kept) |> max(0)
        window = letters |> Enum.slice(first, kept) |> Enum.join()
        {lead, window} = if first > 0, do: {ellipsis, String.trim_leading(window)}, else: {"", window}

        {window, trail} =
          if first + kept < count, do: {String.trim_trailing(window), ellipsis}, else: {window, ""}

        lead <> window <> trail
      end

      fits? = &(FontMetrics.width(clipped.(&1), font_size, fm) <= max_width)
      {:truncated, clipped.(most_letters_that_fit(fits?, 0, count - 1))}
    end
  end

  @doc """
  Measure the width of text in pixels.

  ## Parameters
  - `text`: The text string to measure
  - `opts`: Optional keyword list
    - `:font` - Font to use (default: :roboto)
    - `:font_size` - Font size (default: 16)

  ## Returns
  - `{:ok, width}` - Width in pixels
  - `{:error, reason}` - If font metrics can't be loaded
  """
  def measure_text(text, opts \\ []) do
    font = Keyword.get(opts, :font, @default_font)
    font_size = Keyword.get(opts, :font_size, @default_font_size)

    case Static.meta(font) do
      {:ok, {Static.Font, fm}} ->
        {:ok, FontMetrics.width(text, font_size, fm)}

      error ->
        {:error, {:font_metrics_unavailable, error}}
    end
  end

  # Private functions

  defp truncate_to_width(text, max_width, ellipsis, font_size, fm) do
    ellipsis_width = FontMetrics.width(ellipsis, font_size, fm)
    available_width = max_width - ellipsis_width

    # Binary search for the longest prefix that fits
    truncated = find_max_fitting_prefix(text, available_width, font_size, fm)

    # A cut just after a space would read "word ...": drop the gap, as
    # TextField's `ellipsis:` does (Merlinex M-532)
    {:truncated, String.trim_trailing(truncated) <> ellipsis}
  end

  defp find_max_fitting_prefix(text, max_width, font_size, fm) do
    graphemes = String.graphemes(text)
    do_find_prefix(graphemes, [], max_width, font_size, fm)
  end

  # Iteratively add characters until we exceed the width
  defp do_find_prefix([], acc, _max_width, _font_size, _fm) do
    acc |> Enum.reverse() |> Enum.join()
  end

  defp do_find_prefix([char | rest], acc, max_width, font_size, fm) do
    candidate = [char | acc] |> Enum.reverse() |> Enum.join()
    width = FontMetrics.width(candidate, font_size, fm)

    if width <= max_width do
      # Still fits, continue adding
      do_find_prefix(rest, [char | acc], max_width, font_size, fm)
    else
      # Exceeds width, return what we had before
      acc |> Enum.reverse() |> Enum.join()
    end
  end

  # The largest count in `fits..unknown` whose clipped text fits: every count
  # up to `fits` is taken to fit, every count above `unknown` does not
  defp most_letters_that_fit(_fits?, fits, fits), do: fits

  defp most_letters_that_fit(fits?, fits, unknown) do
    mid = div(fits + unknown + 1, 2)

    if fits?.(mid),
      do: most_letters_that_fit(fits?, mid, unknown),
      else: most_letters_that_fit(fits?, fits, mid - 1)
  end
end
