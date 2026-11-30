// pg_get_functiondef emits SET search_path TO 'pg_catalog'. Accept that
// equivalent spelling without accepting additional or user-controlled schemas.
export function hasFixedSearchPath(header) {
  return /\bset\s+search_path\s*(?:=|\bto\b)\s*(?:pg_catalog|'pg_catalog'|'')(?!\s*,)(?:\s|$)/i.test(header);
}
