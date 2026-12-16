defmodule Pozdedal.Play.Player do
  @moduledoc """
  A guest: a nickname tied to a random token kept in the browser's session
  cookie. Only a hash of the token is stored. A bot (`bot: true`) is a player
  whose moves the match server makes; its token is thrown away.
  """

  use Ash.Resource,
    otp_app: :pozdedal,
    domain: Pozdedal.Play,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "players"
    repo Pozdedal.Repo
  end

  actions do
    defaults [:read]

    create :bot do
      description "A computer player, added to a lobby by its host."
      accept [:nickname]
      change set_attribute(:bot, true)

      change fn changeset, _context ->
        token = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64()
        Ash.Changeset.force_change_attribute(changeset, :token_hash, hash_token(token))
      end
    end

    create :register do
      description "Creates the guest for a token, or renames it."
      accept [:nickname]
      argument :token, :string, allow_nil?: false, sensitive?: true
      upsert? true
      upsert_identity :unique_token
      upsert_fields [:nickname]

      change fn changeset, _context ->
        token = Ash.Changeset.get_argument(changeset, :token)
        Ash.Changeset.force_change_attribute(changeset, :token_hash, hash_token(token))
      end
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :nickname, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 24, trim?: true]

    attribute :bot, :boolean, allow_nil?: false, default: false, public?: true
    attribute :token_hash, :string, allow_nil?: false, sensitive?: true
    timestamps()
  end

  identities do
    identity :unique_token, [:token_hash]
  end

  @doc "The stored form of a guest token."
  @spec hash_token(String.t()) :: String.t()
  def hash_token(token), do: :sha256 |> :crypto.hash(token) |> Base.encode16(case: :lower)
end
