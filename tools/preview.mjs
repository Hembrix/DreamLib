import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const root=fileURLToPath(new URL('../mobile/build/web/',import.meta.url));
const types={'.html':'text/html; charset=utf-8','.js':'text/javascript','.wasm':'application/wasm','.json':'application/json','.png':'image/png','.css':'text/css'};
const port=8174;
const cache=new Map();
async function feed(url,res){
  // Only public series RSS. Never forward cookies, client headers or arbitrary URLs.
  const key=url.pathname+url.search;
  if(!/^\/feeds\/[a-z]{2}\/[a-z0-9-]{1,80}\/[a-z0-9-]{1,160}\/rss\?title_no=\d{1,12}$/.test(key)){
    res.writeHead(400).end();return;
  }
  let hit=cache.get(key);
  if(!hit||hit.until<Date.now()){
    const response=await fetch('https://www.webtoons.com'+key.slice(6),{redirect:'error',signal:AbortSignal.timeout(12000)});
    if(!response.ok){res.writeHead(response.status).end();return;}
    if(!response.headers.get('content-type')?.includes('xml'))throw Error('Not XML');
    const parts=[];
    let size=0;
    for await(const part of response.body){
      size+=part.length;
      if(size>1048576)throw Error('Too large');
      parts.push(part);
    }
    hit={data:Buffer.concat(parts),until:Date.now()+60000};
    if(cache.size>=32)cache.delete(cache.keys().next().value);
    cache.set(key,hit);
  }
  res.writeHead(200,{'Content-Type':'application/rss+xml; charset=utf-8','Cache-Control':'no-store','Content-Security-Policy':"default-src 'none'"}).end(hit.data);
}
http.createServer(async(req,res)=>{
  try{
    if(req.headers.host!=='127.0.0.1:'+port||req.method!=='GET'){res.writeHead(403).end();return;}
    const url=new URL(req.url,'http://127.0.0.1');
    if(url.pathname.startsWith('/feeds/')){
      if(req.headers['sec-fetch-site']==='cross-site'){res.writeHead(403).end();return;}
      await feed(url,res);return;
    }
    const file=path.resolve(root,'.'+(url.pathname==='/'?'/index.html':url.pathname));
    if(!file.startsWith(root)||!fs.existsSync(file)||!fs.statSync(file).isFile()){res.writeHead(404).end();return;}
    res.setHeader('Content-Type',types[path.extname(file)]||'application/octet-stream');
    fs.createReadStream(file).on('error',()=>res.destroy()).pipe(res);
  }catch{res.writeHead(502).end();}
}).listen(port,'127.0.0.1');
