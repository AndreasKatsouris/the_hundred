// Applies the saved colour theme before the page paints, so Masters mode never flashes the default colours.
(function(){try{if(localStorage.getItem('hundredTheme')==='masters'){document.documentElement.setAttribute('data-theme','masters');var m=document.querySelector('meta[name=theme-color]');if(m)m.content='#006747'}}catch(e){}})();
