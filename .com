// ============【新增配置 开始】============
const AREA_PASSWORDS = {
  rainbow18: "liang216",
  official: "liang2160"
};
const unlockedAreas = {
  rainbow18: false,
  official: false
};

// 两套角色库
const DECK10 = ["狼人","狼人","狼人","预言家","女巫","猎人","村民","村民","村民","村民"];
const DECK18 = ["狼人","狼人","狼人","狼人","狼人","预言家","女巫","猎人","村民","村民","村民","村民","村民","村民","村民","村民","村民","村民"];

const AUTHOR = {
  uid:0,
  name:"未安小土豆",
  password:"wa2026",
  totalGames:"500万亿",
  winRate:"100%",
  level:"500万亿"
};

const gameState = {
  currentArea:null,
  seats:[],
  players:[],
  phase:"idle",
  currentUser:null,
  authorLoggedIn:false
};
// ============【新增配置 结束】============

// ---------------------- 工具函数 新增 ----------------------
function showToast(text){
  const t = document.querySelector(".toast");
  if(!t) return;
  t.textContent = text;
  t.classList.add("on");
  clearTimeout(t._t);
  t._t = setTimeout(()=> t.classList.remove("on"),1800);
}

// 创建空座位数组，不填充人机
function createEmptySeatList(maxGameCount, obsCount=0){
  let arr = [];
  for(let i=1;i<=maxGameCount+obsCount;i++){
    arr.push({
      seatNo:i,
      player:null,
      isSpectator: i>maxGameCount,
      out:false
    })
  }
  return arr;
}

// 10人房间：10游戏位 +2观战
function enterNormalRoom(){
  gameState.currentArea = "normal10";
  gameState.seats = createEmptySeatList(10,2);
  document.getElementById("homeView").style.display="none";
  document.getElementById("roomView").style.display="block";
  renderRoom();
}

//18彩虹天阶房间：18游戏位，无观战
function enterRainbow18Room(){
  gameState.currentArea = "rainbow18";
  gameState.seats = createEmptySeatList(18,0);
  document.getElementById("homeView").style.display="none";
  document.getElementById("roomView").style.display="block";
  renderRoom();
}

//官方房间：10游戏位+2观战，一号位默认作者
function enterOfficialRoom(){
  gameState.currentArea = "official";
  gameState.seats = createEmptySeatList(10,2);
  gameState.seats[0].player = {
    uid:AUTHOR.uid,
    name:AUTHOR.name,
    avatar:""
  };
  document.getElementById("homeView").style.display="none";
  document.getElementById("roomView").style.display="block";
  renderRoom();
}

//密码弹窗打开
function openPasswordModal(areaKey){
  const mask = document.createElement("div");
  mask.className="mask on";
  mask.innerHTML=`
  <div class="card">
    <h3>区域访问密码</h3>
    <p>请输入进入该房间的密码</p>
    <div class="rows">
      <div class="row">
        <div class="ri">🔒</div>
        <input id="pwdInput" placeholder="输入密码" autocomplete="off">
      </div>
    </div>
    <div class="btn-row">
      <button class="btn btn-ghost cancelBtn">取消</button>
      <button class="btn btn-primary confirmBtn">确认</button>
    </div>
  </div>`;
  document.body.appendChild(mask);
  const inp = mask.querySelector("#pwdInput");
  inp.focus();
  mask.querySelector(".cancelBtn").onclick=()=>mask.remove();
  mask.querySelector(".confirmBtn").onclick=()=>{
    const pwd = inp.value.trim();
    if(pwd === AREA_PASSWORDS[areaKey]){
      unlockedAreas[areaKey]=true;
      mask.remove();
      showToast("密码正确，已解锁");
      if(areaKey==="rainbow18") enterRainbow18Room();
      else enterOfficialRoom();
    }else{
      showToast("密码错误！");
    }
  }
}

//大厅点击房间入口：先校验密码
function checkAreaLock(areaKey){
  if(unlockedAreas[areaKey]){
    areaKey==="rainbow18"? enterRainbow18Room(): enterOfficialRoom();
  }else{
    openPasswordModal(areaKey);
  }
}

//聊天添加消息
function addChatMessage(name,text,uid=-1){
  const box = document.querySelector(".room-chat");
  if(!box) return;
  const div = document.createElement("div");
  div.className="cm ai";
  div.innerHTML = `<div class="bub ai"><span class="from">${name}</span>${text}</div>`;
  box.appendChild(div);
  box.scrollTop = box.scrollHeight;
}

// 【聊天框下方独立身份提示块】
function showPrivateRoleBox(roleText){
  let tipDom = document.getElementById("privateRoleTipBox");
  if(!tipDom){
    tipDom = document.createElement("div");
    tipDom.id="privateRoleTipBox";
    tipDom.style=`margin:8px 12px;padding:12px;border-radius:14px;text-align:center;font-weight:bold;font-size:15px;
    background:linear-gradient(135deg,#6d28d9,#be185d);color:#fff;z-index:10`;
    const chatDom = document.querySelector(".room-chat");
    if(chatDom) chatDom.after(tipDom);
  }
  tipDom.innerText = `你的身份：${roleText}`;
  tipDom.style.display = "block";
}
function hidePrivateRoleBox(){
  const tipDom = document.getElementById("privateRoleTipBox");
  if(tipDom) tipDom.style.display="none";
}

//分配身份：后台保存，页面不显示
function assignRoleForGame(deck){
  return gameState.seats
    .filter(s=> s.player && !s.isSpectator)
    .map((s,idx)=>{
      return {
        ...s.player,
        seatNo:s.seatNo,
        role:deck[idx],
        alive:true
      }
    })
}

//天亮播报出局，**只报座位号+名字，不报身份**
function announceNightDead(deads){
  const namesStr = deads.map(p=>`${p.seatNo}号${p.name}`).join("、");
  addChatMessage("法官",`天亮了，昨晚 ${namesStr} 出局`,-1);
  deads.forEach(p=>{
    const s = gameState.seats.find(ss=>ss.seatNo===p.seatNo);
    if(s) s.out = true;
  })
  renderRoom();
}

//开始游戏
function startGame(){
  //校验房间解锁
  if(gameState.currentArea==="rainbow18" && !unlockedAreas.rainbow18){
    showToast("请先解锁彩虹天阶区");
    return;
  }
  if(gameState.currentArea==="official" && !unlockedAreas.official){
    showToast("请先解锁官方区");
    return;
  }

  let deck;
  if(gameState.currentArea === "rainbow18") deck = DECK18;
  else deck = DECK10;

  gameState.players = assignRoleForGame(deck);
  gameState.phase = "night";
  hidePrivateRoleBox();

  addChatMessage("法官","天黑请闭眼……",-1);

  //给自己展示身份
  const me = gameState.players.find(p=> String(p.uid) === String(gameState.currentUser));
  if(me){
    showPrivateRoleBox(me.role);
  }

  //作者仅控制台F12可以看全部身份，页面看不到
  gameState.players.forEach(p=>{
    if(Number(p.uid) === AUTHOR.uid){
      console.log("【作者后台查看】座位"+p.seatNo+"｜名字"+p.name+"｜身份"+p.role);
    }
  })
  renderRoom();
}

//座位点击 官方区作者：移动、踢出玩家
function onSeatOperateClick(seatNo){
  if(gameState.currentArea !== "official") return;
  if(!gameState.authorLoggedIn){
    showToast("只有作者可以移动或移出玩家");
    return;
  }
  const seat = gameState.seats[seatNo-1];
  if(!seat || !seat.player) return;
  if(Number(seat.player.uid) === AUTHOR.uid){
    showToast("作者不能被移出");
    return;
  }
  const act = prompt("输入：1移动座位｜2移出房间");
  if(act === "2"){
    seat.player = null;
    renderRoom();
    showToast("已移出该玩家");
  }else if(act === "1"){
    const targetNo = parseInt(prompt("输入目标座位号"));
    if(!targetNo || targetNo<1 || targetNo>10){
      showToast("座位号错误");
      return;
    }
    const targetSeat = gameState.seats[targetNo-1];
    if(targetSeat.isSpectator){
      showToast("不能移动到观战位");
      return;
    }
    const temp = targetSeat.player;
    targetSeat.player = seat.player;
    seat.player = temp;
    renderRoom();
    showToast("座位已移动完成");
  }
}

//作者登录
function authorLogin(){
  const inputPwd = prompt("请输入作者密码");
  if(inputPwd === AUTHOR.password){
    gameState.authorLoggedIn = true;
    showToast("作者登录成功");
  }else{
    showToast("密码错误");
  }
}

// ---------------------- 【这里粘贴你原来项目全部旧JS代码！！！】----------------------
// 你的旧代码全部粘贴到下面，例如 renderRoom()、页面切换、渲染座位、大厅点击、游戏原有逻辑全部放这里！！！
// 示例：
// function renderRoom(){
//    你原本渲染座位的代码
// }

