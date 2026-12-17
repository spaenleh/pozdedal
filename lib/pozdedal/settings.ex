defmodule Pozdedal.Settings do
  @moduledoc """
  The variant settings of a game, chosen before it starts (hot-seat setup or
  the online lobby). Stored on a match as a JSON map (`to_map/1`), turned
  into `Pozdedal.Engine.Game.new/3` options by `game_opts/1`.

  `deck` is `:set` (the cards of a card set) or `:generated` (fresh cards
  from `Pozdedal.Engine.Generator`, shaped by `card_count`, `treasures` per
  card and number of treasure `kinds`).
  """

  alias Pozdedal.Engine.{Bot, Generator}

  defstruct hand_size: 2,
            mode: :normal,
            deck: :set,
            card_count: 50,
            treasures: 2,
            kinds: 25,
            bot_level: :casual

  @type t :: %__MODULE__{
          hand_size: pos_integer(),
          mode: Pozdedal.Engine.Game.mode(),
          deck: :set | :generated,
          card_count: pos_integer(),
          treasures: 1..3,
          kinds: pos_integer(),
          bot_level: Bot.level()
        }

  @hand_sizes 1..4
  @modes [:easy, :normal, :hard]
  @decks [:set, :generated]
  @card_counts [30, 50, 70]
  @treasure_counts 1..3
  @kind_counts 8..25

  def hand_sizes, do: @hand_sizes
  def modes, do: @modes
  def card_counts, do: @card_counts
  def treasure_counts, do: @treasure_counts
  def kind_counts, do: @kind_counts

  @doc """
  Reads settings from form params or a stored map (string or atom keys).
  Missing or unknown values fall back to the defaults.
  """
  @spec parse(map() | nil) :: t()
  def parse(nil), do: %__MODULE__{}

  def parse(params) do
    params = Map.new(params, fn {k, v} -> {to_string(k), v} end)
    default = %__MODULE__{}

    %__MODULE__{
      hand_size: int_in(params["hand_size"], @hand_sizes, default.hand_size),
      mode: one_of(params["mode"], @modes, default.mode),
      deck: one_of(params["deck"], @decks, default.deck),
      card_count: int_in(params["card_count"], @card_counts, default.card_count),
      treasures: int_in(params["treasures"], @treasure_counts, default.treasures),
      kinds: int_in(params["kinds"], @kind_counts, default.kinds),
      bot_level: one_of(params["bot_level"], Bot.levels(), default.bot_level)
    }
  end

  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = s) do
    s
    |> Map.from_struct()
    |> Map.new(fn
      {k, v} when is_atom(v) -> {to_string(k), to_string(v)}
      {k, v} -> {to_string(k), v}
    end)
  end

  @doc "The cards to play with: the set's cards, or a set generated from `seed`."
  @spec cards(t(), integer(), [Pozdedal.Engine.Card.t()]) :: [Pozdedal.Engine.Card.t()]
  def cards(%__MODULE__{deck: :set}, _seed, set_cards), do: set_cards

  def cards(%__MODULE__{deck: :generated} = s, seed, _set_cards),
    do: Generator.generate(seed, count: s.card_count, treasures: s.treasures, kinds: s.kinds)

  @spec game_opts(t()) :: keyword()
  def game_opts(%__MODULE__{} = s), do: [hand_size: s.hand_size, mode: s.mode]

  @doc "A short human summary, e.g. \"hand of 2 · Normal\"."
  @spec describe(t()) :: String.t()
  def describe(%__MODULE__{} = s) do
    deck =
      case s.deck do
        :set ->
          nil

        :generated ->
          "#{s.card_count} random cards, #{s.treasures} treasure(s) each, #{s.kinds} kinds"
      end

    Enum.join(Enum.reject([deck, "hand of #{s.hand_size}", mode_label(s.mode)], &is_nil/1), " · ")
  end

  def bot_level_label(:beginner), do: "Beginner"
  def bot_level_label(:casual), do: "Casual"
  def bot_level_label(:expert), do: "Expert"

  def bot_level_help(:beginner), do: "plays at random, misses harvests"
  def bot_level_help(:casual), do: "sees some good moves, not all"
  def bot_level_help(:expert), do: "always finds the biggest harvest"

  def mode_label(:easy), do: "Easy"
  def mode_label(:normal), do: "Normal"
  def mode_label(:hard), do: "Hard"

  def mode_help(:easy), do: "harvestable cards are highlighted"
  def mode_help(:normal), do: "a wrong claim is explained, try again"
  def mode_help(:hard), do: "a wrong claim ends your turn"

  defp int_in(value, range, default) when is_integer(value),
    do: if(value in range, do: value, else: default)

  defp int_in(value, range, default) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} -> int_in(n, range, default)
      _ -> default
    end
  end

  defp int_in(_value, _range, default), do: default

  defp one_of(value, allowed, default) when is_atom(value),
    do: if(value in allowed, do: value, else: default)

  defp one_of(value, allowed, default) when is_binary(value),
    do: Enum.find(allowed, default, &(Atom.to_string(&1) == value))

  defp one_of(_value, _allowed, default), do: default
end
