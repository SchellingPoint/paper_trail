defmodule PaperTrail.OriginatorPermalinkTest do
  use ExUnit.Case, async: false

  alias PaperTrail.Serializer
  alias PaperTrail.Version

  @repo PaperTrail.RepoClient.repo()
  @user %User{id: 7, token: "token", username: "8f161d0c-8c5b-4ae1-8a5a-6f56f1349e99"}
  @company %SimpleCompany{id: 3, name: "Acme LLC"}

  describe "make_version_struct/3 with :originator_permalink set to :username" do
    test "an insert copies the originator's username" do
      version = Serializer.make_version_struct(%{event: "insert"}, @company, originator: @user)

      assert version.originator_permalink == @user.username
    end

    test "an update copies the originator's username" do
      changeset = SimpleCompany.changeset(@company, %{city: "Greenwich"})
      version = Serializer.make_version_struct(%{event: "update"}, changeset, user: @user)

      assert version.originator_permalink == @user.username
    end

    test "a delete copies the originator's username" do
      version = Serializer.make_version_struct(%{event: "delete"}, @company, originator: @user)

      assert version.originator_permalink == @user.username
    end

    test "a version with no originator has no permalink" do
      version = Serializer.make_version_struct(%{event: "insert"}, @company, [])

      assert version.originator_permalink == nil
    end
  end

  describe "PaperTrail.insert/2" do
    setup do
      @repo.delete_all(Version)
      @repo.delete_all(SimpleCompany)
      @repo.delete_all(User)

      on_exit(fn ->
        @repo.delete_all(Version)
        @repo.delete_all(SimpleCompany)
        @repo.delete_all(User)
      end)
    end

    test "stores the originator's username in the version row" do
      user =
        @repo.insert!(%User{token: "token", username: "0d9c2c43-0a8e-4bb8-9a3f-3f4b7b1b7f52"})

      {:ok, %{version: version}} =
        %SimpleCompany{}
        |> SimpleCompany.changeset(%{name: "Acme LLC"})
        |> PaperTrail.insert(originator: user)

      assert @repo.get!(Version, version.id).originator_permalink == user.username
    end
  end
end
