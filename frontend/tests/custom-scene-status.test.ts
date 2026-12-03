import {test} from 'node:test';
import assert from 'node:assert/strict';
import {customSceneStatus} from '../lib/custom-scene-status.ts';

const ready = {connected:true,busy:false,prompt:'A blue lake at night.',hasImage:true};
test('selected image and authored prompt can start before server acknowledgements',()=>{
  assert.equal(customSceneStatus(ready).canStart,true);
});
test('incomplete drafts state their blocker',()=>{
  assert.match(customSceneStatus({...ready,connected:false}).reason!,/Connect/);
  assert.match(customSceneStatus({...ready,prompt:'  '}).reason!,/提示词/);
  assert.match(customSceneStatus({...ready,hasImage:false}).reason!,/图片/);
});
test('an in-flight upload cannot start a second request',()=>{
  assert.equal(customSceneStatus({...ready,busy:true}).canStart,false);
});
