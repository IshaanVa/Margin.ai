localStorage.setItem('marginOnboardingDone','yes')
const fake = {calls:[], prefs:{}, choice:'', ask:()=>''}
window.webkit = {messageHandlers:{margin:{postMessage:async m=>{
  fake.calls.push(m)
  switch(m.action){
    case 'preferences':return fake.prefs
    case 'load':return '[]'
    case 'symbols':return {}
    case 'modelList':if(fake.discovery)return fake.discovery;return {ollama:['study'],cloud:[],default:fake.choice}
    case 'ask':return fake.ask()
    default:return ''
  }
}}}}
