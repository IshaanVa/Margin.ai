const results={}
const check=(name,value)=>results[name]=!!value
check('heading literal hash',md('# C#').textContent==='C#')
check('code fence with info is content',md('~~~js\na\n~~~js\nb\n~~~~').querySelector('pre').textContent.includes('b'))
check('HTML inert',!md('<img src=x onerror=alert(1)>').querySelector('img'))
check('unsafe links',!md('[click](javascript:alert)').querySelector('a'))
check('bold text',md('**example**').querySelector('strong')?.textContent==='example')
refreshPrefSections()
check('section defaults',!$('#pref-body-general').inert&&!$('#pref-body-appearance').inert&&$('#pref-body-models').inert)
$('#pref-toggle-models').click()
setPrefSection('models',false)
refreshPrefSections()
check('saved disclosure',!$('#pref-body-models').inert)
await chooseWindowSize()
check('old native blocked',!fake.calls.some(m=>m.action==='sizePicker')&&!$('#sizeUnavailableSettings').hidden)
fake.prefs={sizePickerVersion:version}
await chooseWindowSize()
check('picker handshake',fake.calls.some(m=>m.action==='sizePicker'&&m.text===command))
showSizeState('empty')
check('empty preview',$('#sizeAnswer').hidden)
showSizeState('response')
sizePickerReadout()
check('response readout',!$('#sizeAnswer').hidden&&$('#sizeReadout').textContent==='480 × 360 pt')
fake.prefs={bindings,glassActive:.35,glassInactive:.25,glassMin:.1,glassMax:.92,dreaming:true}
await warm()
fake.prefs={...fake.prefs,glassActive:.72,dreaming:false,defaultModel:fake.choice}
fake.choice='study'
fake.prefs.defaultModel=fake.choice
await summon({mode:'selection'})
check('warm pane adopts changed default',model.value==='study')
check('fresh appearance on summon',$('#glassActiveOut').textContent==='72%')
applyPreferences(fake.prefs)
check('existing pane opacity',$('#glassActiveOut').textContent==='72%'&&$('#glassInactiveOut').textContent==='25%')
check('disabled dream button',$('#dreamNow').disabled)
model.value=''
await models()
check('active selection preserved',model.value==='')
let discovered
fake.discovery=new Promise(resolve=>discovered=resolve)
fake.prefs.defaultModel='study'
await summon({mode:'selection'})
check('default before discovery completes',model.value==='study')
model.value=''
model.dispatchEvent(new Event('change'))
discovered({ollama:['study'],cloud:[],default:'study'})
await new Promise(resolve=>setTimeout(resolve,0))
check('discovery respects manual choice',model.value==='')
fake.discovery=null
let release
fake.ask=()=>new Promise(resolve=>release=resolve)
const job={question:'draft',choice:'',turnScope:'selection'}
queue.push(job)
const running=respond()
streamUpdate('stale','wrong')
check('ignore stale stream',!streamText)
streamUpdate(streamID,'partial')
check('partial answer',pending.textContent.includes('partial'))
pending.querySelector('button').click()
streamUpdate(streamID,'late')
check('stop dispatched',fake.calls.some(m=>m.action==='stop'&&m.text===streamID)&&streamText==='partial')
release('late')
await running
check('stop keeps draft',!current&&!busy&&input.value==='draft'&&!queue.length)
input.value=''
fake.ask=()=>{throw new Error('model|Missing credential')}
queue.push(job,{...job,question:'queued'})
await respond()
check('failed queue restored',input.value==='draft\nqueued'&&!queue.length&&!busy)
check('model error shown',$('#notice').textContent.includes('Missing credential'))
check('timeout classified',describe(timeoutError()).kind==='timeout')
return results
