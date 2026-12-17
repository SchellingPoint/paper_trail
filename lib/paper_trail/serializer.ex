defmodule PaperTrail.Serializer do
  @moduledoc """
  Serialization functions to create a version struct
  """

  alias PaperTrail.RepoClient
  alias PaperTrail.Version

  @type model :: struct() | Ecto.Changeset.t()
  @type options :: Keyword.t()
  @type primary_key :: integer() | String.t()

  @doc """
  Creates a version struct for a model and a specific changeset action
  """
  @spec make_version_struct(map(), model(), options()) :: Version.t()
  def make_version_struct(%{event: "insert"}, model, options) do
    originator = RepoClient.originator()
    originator_ref = options[originator[:name]] || options[:originator]

    %Version{
      event: "insert",
      item_type: get_item_type(model),
      item_id: get_model_id(model),
      item_changes: serialize(model),
      origin: options[:origin],
      meta: options[:meta]
    }
    |> put_originator_id(originator_ref)
    |> put_originator_permalink(originator_ref)
    |> add_prefix(options[:prefix])
  end

  def make_version_struct(%{event: "update"}, changeset, options) do
    originator = RepoClient.originator()
    originator_ref = options[originator[:name]] || options[:originator]

    %Version{
      event: "update",
      item_type: get_item_type(changeset),
      item_id: get_model_id(changeset),
      item_changes: serialize_changes(changeset),
      origin: options[:origin],
      meta: options[:meta]
    }
    |> put_originator_id(originator_ref)
    |> put_originator_permalink(originator_ref)
    |> add_prefix(options[:prefix])
  end

  def make_version_struct(%{event: "delete"}, model_or_changeset, options) do
    originator = RepoClient.originator()
    originator_ref = options[originator[:name]] || options[:originator]

    %Version{
      event: "delete",
      item_type: get_item_type(model_or_changeset),
      item_id: get_model_id(model_or_changeset),
      item_changes: serialize(model_or_changeset),
      origin: options[:origin],
      meta: options[:meta]
    }
    |> put_originator_id(originator_ref)
    |> put_originator_permalink(originator_ref)
    |> add_prefix(options[:prefix])
  end

  @doc """
  Returns the last primary key value of a table
  """
  @spec get_sequence_id(model() | String.t()) :: primary_key()
  def get_sequence_id(%Ecto.Changeset{data: data}) do
    get_sequence_id(data)
  end

  def get_sequence_id(%schema{}) do
    :source
    |> schema.__schema__()
    |> get_sequence_id()
  end

  def get_sequence_id(table_name) when is_binary(table_name) do
    Ecto.Adapters.SQL.query!(RepoClient.repo(), "select last_value FROM #{table_name}_id_seq").rows
    |> List.first()
    |> List.first()
  end

  @doc """
  Shows DB representation of an Ecto model, filters relationships and virtual attributes from an Ecto.Changeset or %ModelStruct{}
  """
  @spec serialize(nil | Ecto.Changeset.t() | struct()) :: nil | map()
  def serialize(nil), do: nil
  def serialize(%Ecto.Changeset{data: data}), do: serialize(data)

  def serialize(%schema{} = model) do
    model
    |> Ecto.embedded_dump(:json)
    |> Map.merge(dumped_fields(schema, model))
  end

  @doc """
  Dumps changes using Ecto fields
  """
  @spec serialize_changes(Ecto.Changeset.t()) :: map()
  def serialize_changes(%Ecto.Changeset{changes: changes, data: %schema{}} = changeset) do
    changed_fields =
      changes
      |> Map.keys()
      |> Enum.map(fn key -> {key, schema.__schema__(:field_source, key)} end)

    columns = Enum.map(changed_fields, fn {_, column} -> column end)

    changeset
    |> serialize_model_changes()
    |> serialize()
    |> Map.take(columns)
    |> Map.new(fn {key, value} ->
      case Enum.find(changed_fields, fn {_field, column} -> column == key end) do
        {field, _column} -> {field, value}
      end
    end)
  end

  @doc """
  Adds a prefix to the Ecto schema
  """
  @spec add_prefix(Ecto.Schema.schema(), nil | String.t()) :: Ecto.Schema.schema()
  def add_prefix(schema, nil), do: schema
  def add_prefix(schema, prefix), do: Ecto.put_meta(schema, prefix: prefix)

  @doc """
  Returns the model type, which is the last module name
  """
  @spec get_item_type(model()) :: String.t()
  def get_item_type(%Ecto.Changeset{data: data}), do: get_item_type(data)
  def get_item_type(%schema{}), do: schema |> Module.split() |> List.last()

  @doc """
  Returns the model primary id
  """
  @spec get_model_id(model()) :: primary_key()
  def get_model_id(%Ecto.Changeset{data: data}), do: get_model_id(data)

  def get_model_id(model) do
    {_, model_id} = List.first(Ecto.primary_key(model))

    case PaperTrail.Version.__schema__(:type, :item_id) do
      :integer ->
        model_id

      _ ->
        "#{model_id}"
    end
  end

  # A type that embeds as itself (`embed_as/1` returning `:self`) never has
  # `dump/1` called by `Ecto.embedded_dump/2`. For a type whose `dump/1`
  # encrypts, that writes the plaintext into `item_changes`. Fields of a type
  # listed in `:dumped_types` are stored as their dumped value instead,
  # Base64-encoded because a dumped value need not be valid UTF-8 and
  # `item_changes` is JSON.
  @spec dumped_fields(module(), struct()) :: map()
  defp dumped_fields(schema, model) do
    dumped_types = RepoClient.dumped_types()

    for field <- schema.__schema__(:fields),
        type = schema.__schema__(:type, field),
        type in dumped_types,
        into: %{} do
      {schema.__schema__(:field_source, field), encode_dumped(type, Map.fetch!(model, field))}
    end
  end

  @spec encode_dumped(Ecto.Type.t(), term()) :: nil | String.t()
  defp encode_dumped(_type, nil), do: nil

  defp encode_dumped(type, value) do
    {:ok, dumped} = Ecto.Type.dump(type, value)
    Base.encode64(dumped)
  end

  @spec serialize_model_changes(nil) :: nil
  defp serialize_model_changes(nil), do: nil

  @spec serialize_model_changes(Ecto.Changeset.t()) :: map()
  defp serialize_model_changes(%Ecto.Changeset{data: %schema{}} = changeset) do
    field_values = serialize_model_field_changes(changeset)
    embed_values = serialize_model_embed_changes(changeset)

    field_values
    |> Map.merge(embed_values)
    |> then(&struct(schema, &1))
  end

  defp serialize_model_field_changes(%Ecto.Changeset{data: %schema{}, changes: changes}) do
    change_keys = changes |> Map.keys() |> MapSet.new()

    field_keys =
      :fields
      |> schema.__schema__()
      |> MapSet.new()
      |> MapSet.intersection(change_keys)
      |> MapSet.to_list()

    Map.take(changes, field_keys)
  end

  defp serialize_model_embed_changes(%Ecto.Changeset{data: %schema{}, changes: changes}) do
    change_keys = changes |> Map.keys() |> MapSet.new()

    embed_keys =
      :embeds
      |> schema.__schema__()
      |> MapSet.new()
      |> MapSet.intersection(change_keys)
      |> MapSet.to_list()

    changes
    |> Map.take(embed_keys)
    |> Map.new(fn {key, value} ->
      case schema.__schema__(:embed, key) do
        %Ecto.Embedded{cardinality: :one} -> {key, serialize_model_changes(value)}
        %Ecto.Embedded{cardinality: :many} -> {key, Enum.map(value, &serialize_model_changes/1)}
      end
    end)
  end

  # Sets the originator's id, unless the :originator_id setting is false, when
  # the version has no originator_id field.
  defp put_originator_id(version, originator_ref),
    do: put_originator_id(version, originator_ref, RepoClient.originator_id?())

  defp put_originator_id(version, _originator_ref, false), do: version
  defp put_originator_id(version, nil, true), do: %{version | originator_id: nil}
  defp put_originator_id(version, %{id: id}, true), do: %{version | originator_id: id}

  defp put_originator_id(version, originator_ref, true) when is_struct(originator_ref),
    do: %{version | originator_id: get_model_id(originator_ref)}

  # Copies the originator's permalink field, named by the :originator_permalink
  # setting, into the version. Without the setting the version has no such field.
  defp put_originator_permalink(version, originator_ref),
    do: put_originator_permalink(version, originator_ref, RepoClient.originator_permalink())

  defp put_originator_permalink(version, _originator_ref, nil), do: version
  defp put_originator_permalink(version, nil, _field), do: version

  defp put_originator_permalink(version, originator_ref, field) when is_map(originator_ref),
    do: %{version | originator_permalink: Map.get(originator_ref, field)}
end
