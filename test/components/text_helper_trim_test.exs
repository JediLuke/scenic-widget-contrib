defmodule ScenicWidgets.TextHelperTrimTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.MenuBar.TextHelper

  # Merlinex M-532 (F-435): a row whose cut fell just after a space read
  # "b ..." with a gap before the dots. The cut drops the trailing
  # whitespace before the ellipsis ("b...", never "b ..."), as TextField's
  # `ellipsis:` does since M-490.
  @titles ["Cut b b b b b b b b b b b b b END", "Cutx b b b b b b b b b b b b b END"]

  defp width(text, opts) do
    {:ok, w} = TextHelper.measure_text(text, opts)
    w
  end

  for font <- [:roboto, :roboto_mono] do
    test "no cut of a spaced title leaves whitespace before the ellipsis (#{font})" do
      opts = [font: unquote(font), font_size: 16]

      cuts =
        for title <- @titles, max <- 40..(trunc(width(hd(@titles), opts)) - 1) do
          {:truncated, cut} = TextHelper.truncate_text(title, max, opts)
          {title, max, cut}
        end

      # Some widths must land just after a space, or the test proves nothing
      assert Enum.any?(cuts, fn {title, _max, cut} ->
               prefix = String.replace_suffix(cut, "...", "")
               String.starts_with?(title, prefix <> " ")
             end)

      for {title, max, cut} <- cuts do
        assert String.ends_with?(cut, "..."), "#{inspect(cut)} at #{max}"
        prefix = String.replace_suffix(cut, "...", "")
        refute prefix =~ ~r/\s$/u, "#{inspect(cut)} at #{max} px has a gap before the dots"
        assert String.starts_with?(title, prefix)
        assert width(cut, opts) <= max
      end
    end
  end

  test "a title that fits is left alone, its spaces included" do
    assert TextHelper.truncate_text("a b ", 500, font_size: 16) == {:ok, "a b "}
  end
end
