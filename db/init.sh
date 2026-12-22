set -e
for f in \
  schema.sql \
  seed/seed.sql \
  seed/demo_data.sql \
  seed/demo_data_extra.sql \
  seed/turkey_data.sql \
  seed/category_location_data.sql
do
  psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -q -f "/work/$f"
done