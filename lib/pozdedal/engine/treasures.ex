defmodule Pozdedal.Engine.Treasures do
  @moduledoc """
  The treasure kinds of the original set. Kinds are a closed list so that
  strings from forms or JSON are only ever turned into these atoms.
  """

  @kinds ~w(bat beetle book candelabra cat chest crown dagger dragon dwarf genie ghost gem
            goblet gold_sack helmet key lizard map mouse owl potion ring spider unicorn)a

  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  @doc "Turns a kind name into its atom, or `:error` for an unknown name."
  @spec parse(String.t() | atom()) :: {:ok, atom()} | :error
  def parse(kind) when kind in @kinds, do: {:ok, kind}

  def parse(name) when is_binary(name) do
    case Enum.find(@kinds, &(Atom.to_string(&1) == name)) do
      nil -> :error
      kind -> {:ok, kind}
    end
  end

  def parse(_), do: :error
end
