import test from 'node:test';
import assert from 'node:assert/strict';
import {hasFixedSearchPath} from './sql-search-path.mjs';
test('accepts fixed paths in source and PostgreSQL metadata spelling',()=>{
 for(const value of ["set search_path=pg_catalog as $$","SET search_path TO 'pg_catalog'\nAS $function$","set search_path = '' as $$"])
  assert.equal(hasFixedSearchPath(value),true,value);
});
test('rejects absent, mutable or expanded paths',()=>{
 for(const value of ["security definer as $$","set search_path=public as $$","set search_path='$user' as $$","set search_path=pg_catalog, public as $$","SET search_path TO 'pg_catalog' , public as $$"])
  assert.equal(hasFixedSearchPath(value),false,value);
});
