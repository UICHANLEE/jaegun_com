import { createClient } from "@supabase/supabase-js";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-region", "Content-Type": "application/json" };
Deno.serve(async (req) => {
 if (req.method === "OPTIONS") return new Response(null, { headers: cors });
 if (req.method !== "POST") return new Response(JSON.stringify({ error: "method_not_allowed" }), {status:405,headers:cors});
 const auth=req.headers.get("authorization") ?? "";
 const client=createClient(Deno.env.get("SUPABASE_URL")!,Deno.env.get("SUPABASE_ANON_KEY")!,{global:{headers:{Authorization:auth}}});
 const {data:user,error}=await client.auth.getUser();
 if(error||!user.user) return new Response(JSON.stringify({error:"authentication_required"}),{status:401,headers:cors});
 const allowed=await client.rpc("admin_operations_snapshot");
 if(allowed.error) return new Response(JSON.stringify({error:"admin_required"}),{status:403,headers:cors});
 const until=new Date();const since=new Date(until.getTime()-86400000);
 // Documented contracts: Supabase analytics usage.api-counts; Vercel FOCUS billing charges.
 const suppliers=[{name:"supabase",token:Deno.env.get("SUPABASE_ACCESS_TOKEN"),url:`https://api.supabase.com/v1/projects/${encodeURIComponent(Deno.env.get("SUPABASE_PROJECT_REF")??"")}/analytics/endpoints/usage.api-counts`,configured:!!Deno.env.get("SUPABASE_PROJECT_REF")},
 {name:"vercel",token:Deno.env.get("VERCEL_API_TOKEN"),url:`https://api.vercel.com/v1/billing/charges?teamId=${encodeURIComponent(Deno.env.get("VERCEL_TEAM_ID")??"")}&from=${encodeURIComponent(since.toISOString())}&to=${encodeURIComponent(until.toISOString())}`,configured:!!Deno.env.get("VERCEL_TEAM_ID")}];
 const results=await Promise.all(suppliers.map(async s=>{
 const collected_at=new Date().toISOString();
 if(!s.token||!s.configured) return {provider:s.name,status:"unavailable",collected_at,reason:"provider_credentials_not_configured"};
 try {
 const response=await fetch(s.url,{headers:{Authorization:`Bearer ${s.token}`},signal:AbortSignal.timeout(12000)});
 if(!response.ok) return {provider:s.name,status:"unavailable",collected_at,reason:`provider_http_${response.status}`};
 const text=await response.text();
 if(text.length>2000000) return {provider:s.name,status:"unavailable",collected_at,reason:"provider_response_exceeds_bounded_collection"};
 const payload=s.name==="vercel"?text.split("\n").filter(line=>line.trim()).map(line=>JSON.parse(line)):JSON.parse(text);
 // Return supplier's actual data, not inferred quotas or synthesized percentages.
 return {provider:s.name,status:"collected",collected_at,stale_after_seconds:300,usage:payload};
 }catch{return {provider:s.name,status:"unavailable",collected_at,reason:"provider_request_failed"};}
 }));
 return new Response(JSON.stringify({suppliers:results,quota_notice:"Limits depend on the active supplier plan; no fixed free quota is guaranteed."}),{headers:cors});
});
