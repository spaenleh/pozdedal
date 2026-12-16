defmodule Pozdedal.Catalog.CardDraft do
  @moduledoc """
  Unsaved edits to a card design, in the stored row format. Every operation
  keeps the draft a valid card: treasures stay on path cells, one cell each.
  """

  alias Pozdedal.Engine.Treasures

  defstruct [:code, :rows, :treasures]

  @type t :: %__MODULE__{code: String.t(), rows: [String.t()], treasures: [atom()]}

  @spec new(%{code: String.t(), rows: [String.t()], treasures: [atom()]}) :: t()
  def new(%{code: code, rows: rows, treasures: treasures}),
    do: %__MODULE__{code: code, rows: rows, treasures: treasures}

  @doc "Turns a wall into path and back. Cells holding a treasure are left alone."
  @spec toggle(t(), non_neg_integer(), non_neg_integer()) :: t()
  def toggle(draft, x, y) do
    case char_at(draft, x, y) do
      "#" -> put_char(draft, x, y, ".")
      "." -> put_char(draft, x, y, "#")
      _treasure -> draft
    end
  end

  @doc """
  Moves treasure `n` (1-based) to the cell, which becomes a path. If another
  treasure sits there, the two swap places.
  """
  @spec place(t(), pos_integer(), non_neg_integer(), non_neg_integer()) :: t()
  def place(draft, n, x, y) do
    marker = Integer.to_string(n)
    {old_x, old_y} = find(draft, marker)
    there = char_at(draft, x, y)
    vacated = if there in ["#", "."], do: ".", else: there

    draft
    |> put_char(old_x, old_y, vacated)
    |> put_char(x, y, marker)
  end

  @doc "Sets the kind of treasure `n` (1-based); unknown kinds are ignored."
  @spec set_kind(t(), pos_integer(), String.t() | atom()) :: t()
  def set_kind(draft, n, kind) do
    case Treasures.parse(kind) do
      {:ok, kind} -> %{draft | treasures: List.replace_at(draft.treasures, n - 1, kind)}
      :error -> draft
    end
  end

  @spec to_engine(t()) :: {:ok, Pozdedal.Engine.Card.t()} | {:error, String.t()}
  def to_engine(draft),
    do: Pozdedal.Engine.Card.from_rows(draft.code, draft.rows, draft.treasures)

  defp char_at(draft, x, y), do: draft.rows |> Enum.at(y) |> String.at(x)

  defp put_char(draft, x, y, char) do
    rows =
      List.update_at(draft.rows, y, fn row ->
        row |> String.graphemes() |> List.replace_at(x, char) |> Enum.join()
      end)

    %{draft | rows: rows}
  end

  defp find(draft, marker) do
    Enum.find_value(Enum.with_index(draft.rows), fn {row, y} ->
      case :binary.match(row, marker) do
        {x, 1} -> {x, y}
        :nomatch -> nil
      end
    end)
  end
end
