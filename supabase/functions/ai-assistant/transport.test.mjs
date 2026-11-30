import assert from 'node:assert/strict';
import test from 'node:test';
import { AIError, generate, noticeVersion, parseConfig, readPayload } from './core.ts';
const notice = { version:'test-2026',recipient:'Isolated local test operator',countries:'Local workstation only; no external provider',purpose:'Draft generation',items:'Explicit prompt only',retention:'Test transport in-memory only',refusal:'Decline without affecting other features',contact:'Isolated test operator',termsUrl:'https://huggingface.co/Qwen/Qwen3-4B-Instruct-2507/blob/main/LICENSE',billing:'self-hosted',model:'qwen3:4b-instruct-2507-q4_K_M' };
const limits = {rpm:30,userRpm:3,tpm:100000,dailyRequests:100,dailyBudgetMicrousd:1000000,concurrency:2,maxInputTokens:24000,maxOutputTokens:1000,inputMicrousdPerMillion:1000000,outputMicrousdPerMillion:1000000};
function config(overrides={}) { const env={AI_PROVIDER:'selfhost',AI_MODEL:notice.model,AI_SELF_HOST_URL:'http://127.0.0.1:11434/v1/chat/completions',AI_LOCAL_TRANSPORT:'true',AI_SELF_HOST_RIGHTS_CONFIRMED:'true',AI_TRANSFER_NOTICE_JSON:JSON.stringify(notice),AI_LIMITS_JSON:JSON.stringify(limits),...overrides}; return parseConfig(k=>env[k]); }
async function payload(c) { return {prompt:'개인정보 없이 평화를 위한 짧은 기도문 초안을 써 주세요.',purpose:'prayer',noticeVersion:await noticeVersion(c),requestId:'a1170000-0000-4000-8000-000000000001'}; }
function gateway(overrides={}) { const events=[]; return {events,async actor(){return {userId:'test-actor',sessionId:'test-session'}},async reserve(...args){events.push(['reserve',...args]);return {accepted:true}},async transition(...args){events.push(['transition',...args]);return true},...overrides}; }
const completion=()=>new Response(JSON.stringify({choices:[{message:{content:'검토할 기도문 초안'},finish_reason:'stop'}],usage:{prompt_tokens:50,completion_tokens:20}}),{status:200});
test('provider configuration is explicit and private hosts require deliberate local mode',()=>{
 assert.throws(()=>config({AI_PROVIDER:undefined}),AIError);
 assert.throws(()=>config({AI_LOCAL_TRANSPORT:'false'}),AIError);
 assert.throws(()=>config({AI_SELF_HOST_URL:'http://169.254.169.254/v1/chat/completions'}),AIError);
 assert.throws(()=>config({AI_SELF_HOST_URL:'http://127.0.0.1:11434/v1/chat/completions?secret=x'}),AIError);
 assert.equal(config().provider,'selfhost');
 assert.equal(config({AI_SELF_HOST_RIGHTS_CONFIRMED:'false'}).enabled,false);
});
test('local region is explicit and approval cannot cross into production',async()=>{
 const local=config();
 const production=config({AI_LOCAL_TRANSPORT:'false',AI_SELF_HOST_URL:'https://model.internal.example/v1/chat/completions',AI_SELF_HOST_ALLOWED_HOSTS:'model.internal.example'});
 assert.equal(local.processingRegion,'local-development');
 assert.equal(production.processingRegion,'us-east-1');
 assert.notEqual(await noticeVersion(local),await noticeVersion(production));
 await assert.rejects(generate(await payload(local),production,gateway(),async()=>completion()),e=>e.code==='notice_changed');
});
test('notice is exact-content versioned and no arbitrary private context or actor ID is accepted',async()=>{
 const c=config(),g=gateway(); let calls=0;
 const transport=async()=>{calls++;return completion()};
 await assert.rejects(generate({...await payload(c),noticeVersion:'old'},c,g,transport),e=>e.code==='notice_changed');
 await assert.rejects(generate({...await payload(c),privateContext:'secret'},c,g,transport),e=>e.code==='invalid_request');
 assert.equal(calls,0);assert.equal(g.events.length,0);
});
test('auth or quota denial prevents all provider traffic',async()=>{
 const c=config();let calls=0;const transport=async()=>{calls++;return completion()};
 await assert.rejects(generate(await payload(c),c,gateway({async actor(){throw new AIError('authentication_required',401)}}),transport));
 await assert.rejects(generate(await payload(c),c,gateway({async reserve(){return {accepted:false,code:'user_daily_limit'}}}),transport),e=>e.code==='user_daily_limit');
 assert.equal(calls,0);
});
test('real OpenAI-compatible request transport sends only explicit prompt and settles once',async()=>{
 const c=config(),g=gateway();let calls=0;
 const result=await generate(await payload(c),c,g,async(url,init)=>{calls++;assert.equal(url,c.endpoint);assert.equal(init.redirect,'error');const body=JSON.parse(init.body);assert.equal(body.messages.length,2);assert.equal(body.model,notice.model);assert.equal(body.max_tokens,1000);assert.equal(body.stream,false);assert.equal(body.messages[1].content.includes('개인정보 없이'),true);assert.equal(JSON.stringify(body).includes('test-actor'),false);return completion()});
 assert.equal(result.answer,'검토할 기도문 초안');assert.equal(result.draftOnly,true);assert.equal(calls,1);
 assert.deepEqual(g.events.filter(e=>e[0]==='transition').map(e=>e[3]),['dispatched','completed']);
});
test('Gemini uses server header key and no history or provider key in URL',async()=>{
 const c=config({AI_PROVIDER:'gemini',AI_MODEL:'gemini-configured',GEMINI_API_KEY:'test-secret',AI_PROVIDER_ELIGIBILITY_APPROVED:'true',AI_PROVIDER_RIGHTS_REFERENCE:'test-only-agreement',AI_PAID_BILLING_CONFIRMED:'true',AI_TRANSFER_NOTICE_JSON:JSON.stringify({...notice,billing:'paid',model:'gemini-configured',termsUrl:'https://ai.google.dev/gemini-api/terms'})});
 const result=await generate(await payload(c),c,gateway(),async(url,init)=>{assert.equal(url.includes('test-secret'),false);assert.equal(init.headers['x-goog-api-key'],'test-secret');const body=JSON.parse(init.body);assert.equal(body.contents.length,1);assert.equal(body.tools,undefined);return new Response(JSON.stringify({candidates:[{content:{parts:[{text:'실제 공급자 응답 형식 테스트'}]},finishReason:'STOP'}],usageMetadata:{promptTokenCount:20,candidatesTokenCount:10,thoughtsTokenCount:5}}))});
 assert.equal(result.answer,'실제 공급자 응답 형식 테스트');
});
test('definitive rejection refunds but uncertain transport never refunds or retries',async()=>{
 const c=config(),g=gateway();let calls=0;
 await assert.rejects(generate(await payload(c),c,g,async()=>{calls++;return new Response('{}',{status:429})}),e=>e.code==='provider_rate_limit');
 assert.deepEqual(g.events.filter(e=>e[0]==='transition').map(e=>e[3]),['dispatched','released']);assert.equal(calls,1);
 const unknown=gateway();await assert.rejects(generate(await payload(c),c,unknown,async()=>{throw new Error('network')}),e=>e.code==='provider_outcome_unknown');
 assert.deepEqual(unknown.events.filter(e=>e[0]==='transition').map(e=>e[3]),['dispatched','uncertain']);
});
test('cancellation before dispatch refunds, revocation after inference suppresses answer',async()=>{
 const c=config(),g=gateway(),abort=new AbortController();abort.abort();let calls=0;
 await assert.rejects(generate(await payload(c),c,g,async()=>{calls++;return completion()},abort.signal),e=>e.code==='cancelled');assert.equal(calls,0);
 let actorCalls=0;const revoked=gateway({async actor(){actorCalls++;if(actorCalls>2)throw new AIError('actor_or_consent_required',403);return {userId:'test-actor',sessionId:'test-session'}}});
 await assert.rejects(generate(await payload(c),c,revoked,async()=>completion()),e=>e.code==='actor_or_consent_required');
 assert.deepEqual(revoked.events.filter(e=>e[0]==='transition').map(e=>e[3]),['dispatched','completed']);
});
test('request reader rejects oversized or malformed JSON',async()=>{
 await assert.rejects(readPayload(new Request('https://test',{method:'POST',headers:{'content-type':'application/json'},body:'x'.repeat(27000)})),e=>e.code==='input_too_large');
 await assert.rejects(readPayload(new Request('https://test',{method:'POST',headers:{'content-type':'application/json'},body:'[]'})),e=>e.code==='invalid_request');
});
