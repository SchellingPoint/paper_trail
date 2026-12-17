defmodule PaperTrail.UUIDWithCustomNameRepo.Migrations.AddOriginatorPermalinkToVersions do
  use Ecto.Migration

  def change do
    alter table(:versions) do
      add :originator_permalink, :string
    end
  end
end
