const $=s=>document.querySelector(s),$$=s=>[...document.querySelectorAll(s)];
function toast(t){$('.toast')?.remove();const d=document.createElement('div');d.className='toast';d.textContent=t;document.body.append(d);setTimeout(()=>d.remove(),6000)}
document.addEventListener('DOMContentLoaded',()=>{const n=document.createElement('nav');n.innerHTML=['Overview','Projects','Billing','Customers','Team','Settings','Help'].map(x=>`<a href="#${x}">${x}</a>`).join('');document.body.prepend(n)});
