set -e
for f in schema seed demo_data demo_data_extra; do
  psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -q -f "/work/$f.sql"
done