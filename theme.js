// Applies the saved colour theme and app bar style before the page paints, so neither flashes the defaults.
(function(){try{var r=document.documentElement;if(localStorage.getItem('hundredTheme')==='masters'){r.setAttribute('data-theme','masters');var m=document.querySelector('meta[name=theme-color]');if(m)m.content='#006747'}
if(localStorage.getItem('hundredBar')==='dock')r.setAttribute('data-bar','dock')}catch(e){}})();
