SELECT 'CREATE DATABASE tofu_state'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'tofu_state')
\gexec

REVOKE ALL ON DATABASE tofu_state FROM PUBLIC;
