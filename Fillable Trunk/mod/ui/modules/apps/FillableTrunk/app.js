angular.module('beamng.apps')
.directive('fillableTrunk', [function () {
  'use strict'

  var STYLE =
    '.ftk-root{box-sizing:border-box;width:100%;height:100%;padding:10px 12px;display:flex;flex-direction:column;gap:7px;overflow-x:hidden;' +
      'overflow-y:auto;font-family:inherit;color:#f2f4f7;background:linear-gradient(160deg,rgba(26,29,37,0.92),rgba(14,16,21,0.88));' +
      'border-radius:10px;border:1px solid rgba(255,255,255,0.08);user-select:none;}' +
    '.ftk-root::-webkit-scrollbar{width:5px;}.ftk-root::-webkit-scrollbar-thumb{background:#4a5160;border-radius:3px;}' +
    '.ftk-root>*{flex:none;}' +
    '.ftk-head{display:flex;align-items:center;gap:8px;}' +
    '.ftk-title{flex:1;font-size:11px;font-weight:600;letter-spacing:0.1em;text-transform:uppercase;color:#b4bbc7;}' +
    '.ftk-value{font-size:26px;font-weight:700;line-height:1;font-variant-numeric:tabular-nums;color:#7bd88f;}' +
    '.ftk-value.ftk-quiet{color:#e3e6eb;}' +
    '.ftk-gear{width:26px;height:26px;padding:4px;border:0;border-radius:6px;background:transparent;color:#aab2bf;cursor:pointer;}' +
    '.ftk-gear:hover{background:#2f3541;color:#fff;}.ftk-gear.ftk-on{background:#2f3541;color:#7bd88f;}.ftk-gear svg{display:block;width:18px;height:18px;}' +
    '.ftk-slider{-webkit-appearance:none;appearance:none;width:100%;height:20px;margin:0;background:transparent;cursor:pointer;}' +
    '.ftk-slider:focus{outline:none;}.ftk-slider:disabled{opacity:0.45;cursor:default;}' +
    '.ftk-slider::-webkit-slider-runnable-track{height:6px;border-radius:3px;' +
      'background:linear-gradient(to right,#7bd88f 0%,#7bd88f var(--fill),#3a404c var(--fill),#3a404c 100%);}' +
    '.ftk-slider::-webkit-slider-thumb{-webkit-appearance:none;width:18px;height:18px;margin-top:-6px;border-radius:50%;' +
      'background:#fff;border:3px solid #7bd88f;box-shadow:0 1px 4px rgba(0,0,0,0.5);}' +
    '.ftk-row{display:flex;align-items:center;gap:5px;}' +
    '.ftk-btn{flex:1;min-width:0;padding:5px 4px;font:inherit;font-size:12px;font-weight:600;color:#dfe3e9;background:#2a2f39;' +
      'border:1px solid #3d4451;border-radius:6px;cursor:pointer;}' +
    '.ftk-btn:hover{background:#363d4a;}.ftk-btn.ftk-on{color:#0c1a10;background:#7bd88f;border-color:#7bd88f;}' +
    '.ftk-btn:disabled{opacity:0.45;cursor:default;}' +
    '.ftk-options{display:flex;flex-direction:column;gap:7px;padding-top:7px;border-top:1px solid rgba(255,255,255,0.1);font-size:12px;}' +
    '.ftk-label{flex:1;color:#ccd2db;}' +
    '.ftk-switch{flex:none;position:relative;width:34px;height:18px;padding:0;border:0;border-radius:9px;background:#454c5a;cursor:pointer;}' +
    '.ftk-switch::after{content:"";position:absolute;top:2px;left:2px;width:14px;height:14px;border-radius:50%;background:#fff;transition:left 0.12s;}' +
    '.ftk-switch.ftk-on{background:#7bd88f;}.ftk-switch.ftk-on::after{left:18px;}' +
    '.ftk-status{display:flex;align-items:center;gap:6px;margin-top:auto;font-size:11px;color:#b4bbc7;min-height:14px;}' +
    '.ftk-dot{width:7px;height:7px;border-radius:50%;background:#5b6372;flex:none;}' +
    '.ftk-dot.ftk-live{background:#7bd88f;box-shadow:0 0 6px #7bd88f;}' +
    '.ftk-value{font-size:20px;}.ftk-value.ftk-danger{color:#ff6b5b;}' +
    '.ftk-grid{display:grid;grid-template-columns:repeat(3,1fr);gap:4px;}' +
    '.ftk-grid .ftk-btn{display:flex;align-items:center;gap:5px;font-size:11px;line-height:1.1;text-align:left;}' +
    '.ftk-chip{flex:none;width:9px;height:9px;border-radius:50%;border:1px solid rgba(255,255,255,0.35);}' +
    '.ftk-dot.ftk-danger{background:#ff6b5b;box-shadow:0 0 6px #ff6b5b;}'

  var GEAR =
    '<button class="ftk-gear" ng-class="{\'ftk-on\': showOptions}" ng-click="showOptions = !showOptions" title="Options">' +
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round">' +
        '<path d="M4 7h9M19 7h1M4 17h1M11 17h9"></path><circle cx="16" cy="7" r="2.5"></circle><circle cx="8" cy="17" r="2.5"></circle></svg></button>'

  function option (label, model, action) {
    return '<div class="ftk-row"><span class="ftk-label">' + label + '</span>' +
      '<button class="ftk-switch" ng-class="{\'ftk-on\': ' + model + '}" ng-click="' + action + '"></button></div>'
  }

  var DEFAULT_MATERIALS = [
    {id: 'sand', name: 'Sand'}, {id: 'water', name: 'Water'}, {id: 'bowlingBalls', name: 'Bowling balls'},
    {id: 'rocks', name: 'Rocks'}, {id: 'wetConcrete', name: 'Wet concrete'}, {id: 'gunpowder', name: 'Gunpowder'},
    {id: 'packingPeanuts', name: 'Packing peanuts'}, {id: 'rubberDucks', name: 'Rubber ducks'},
    {id: 'iceCubes', name: 'Ice cubes'}, {id: 'orbeez', name: 'Orbeez'}, {id: 'bouncyBalls', name: 'Bouncy balls'}
  ]

  function formatMass (kg) {
    if (kg >= 995) return (kg / 1000).toFixed(1) + ' t'
    return Math.round(kg) + ' kg'
  }

  return {
    template:
      '<div class="bngApp ftk-root">' +
        '<style>' + STYLE + '</style>' +
        '<div class="ftk-head"><span class="ftk-title">Fillable Trunk</span>' +
          '<span class="ftk-value" ng-class="{\'ftk-quiet\': fill <= 0, \'ftk-danger\': material === \'gunpowder\' && fill > 0}">{{ massText() }}</span>' + GEAR + '</div>' +
        '<div class="ftk-row">' +
          '<input class="ftk-slider" type="range" min="0" max="100" step="5" ng-disabled="!canLoad()" style="--fill: {{ fill * 100 }}%">' +
          '<span style="width:38px;text-align:right;font-size:12px;font-variant-numeric:tabular-nums">{{ (fill * 100) | number:0 }}%</span>' +
        '</div>' +
        '<div class="ftk-row">' +
          '<button class="ftk-btn" ng-disabled="!canLoad() || fill <= 0" ng-click="dump()">Dump it out</button>' +
          '<button class="ftk-btn" ng-disabled="!canLoad() || !canRefill" ng-click="refill()">Fill up again</button>' +
        '</div>' +
        '<div class="ftk-grid">' +
          '<button class="ftk-btn" ng-repeat="m in materials" ng-disabled="!canLoad()" ng-class="{\'ftk-on\': m.id === material}" ' +
            'ng-click="chooseMaterial(m.id)"><span class="ftk-chip" ng-style="{background: m.color}"></span>{{ m.name }}</button>' +
        '</div>' +
        '<div class="ftk-options" ng-show="showOptions">' +
          option('Strap the load down', 'options.secured', 'toggle(\'secured\')') +
          option('Refill on vehicle reset', 'options.refillOnReset', 'toggle(\'refillOnReset\')') +
          option('Show the load in open beds', 'options.showLoad', 'toggle(\'showLoad\')') +
        '</div>' +
        '<div class="ftk-status">' +
          '<span class="ftk-dot" ng-class="{\'ftk-live\': fill > 0 && material !== \'gunpowder\', \'ftk-danger\': fill > 0 && material === \'gunpowder\'}"></span>' +
          '<span>{{ statusText() }}</span>' +
        '</div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    scope: true,
    link: function (scope, element) {
      scope.materials = DEFAULT_MATERIALS
      scope.material = 'sand'
      scope.fill = 0
      scope.mass = 0
      scope.volume = 0
      scope.source = ''
      scope.hasVehicle = true
      scope.reason = null
      scope.showOptions = false
      scope.open = false
      scope.canRefill = false
      scope.options = {secured: false, refillOnReset: true, showLoad: true}

      var slider = element[0].querySelector('.ftk-slider')
      var dragging = false
      var lastUserInput = 0
      var sendTimer = null
      var pendingFill = null
      var lastSent = 0
      var SEND_INTERVAL = 80 // ms
      var ECHO_IGNORE = 400  // ms

      function lua (code) {
        if (window.bngApi && bngApi.engineLua) bngApi.engineLua(code)
      }

      function sendFillNow (fill) {
        lastSent = Date.now()
        lua('local e = rawget(_G, "fillableTrunk") if e then e.setFill(' + Number(fill).toFixed(2) + ') end')
      }

      // the weight changes smoothly in the car, so the fill can follow the slider while dragging
      function sendFill (fill) {
        lastUserInput = Date.now()
        pendingFill = fill
        var wait = SEND_INTERVAL - (Date.now() - lastSent)
        if (wait <= 0) {
          sendFillNow(pendingFill)
          pendingFill = null
        } else if (!sendTimer) {
          sendTimer = setTimeout(function () {
            sendTimer = null
            if (pendingFill !== null) { sendFillNow(pendingFill); pendingFill = null }
          }, wait)
        }
      }

      scope.canLoad = function () { return scope.hasVehicle && !scope.reason }

      scope.massText = function () {
        if (scope.fill <= 0) return 'Empty'
        return scope.mass > 0.5 ? formatMass(scope.mass) : Math.round(scope.fill * 100) + '%'
      }

      scope.statusText = function () {
        if (!scope.hasVehicle) return 'No vehicle'
        if (scope.reason) return scope.reason
        if (scope.open && scope.fill > 0) return scope.options.secured ? 'Tailgate open, load strapped down' : 'Tailgate open: the load is falling out'
        if (scope.material === 'gunpowder' && scope.fill > 0) return 'Gunpowder: a hard crash goes boom'
        var area = scope.source === 'estimated' ? 'Estimated cargo area' : 'Cargo area'
        if (scope.volume > 0) return area + ': about ' + Math.round(scope.volume * 1000) + ' L'
        return 'Pick a load and slide to fill'
      }

      scope.chooseMaterial = function (id) {
        scope.material = id
        lastUserInput = Date.now()
        lua('local e = rawget(_G, "fillableTrunk") if e then e.setMaterial("' + id + '") end')
      }

      scope.dump = function () {
        lua('local e = rawget(_G, "fillableTrunk") if e then e.dump() end')
      }

      scope.refill = function () {
        lua('local e = rawget(_G, "fillableTrunk") if e then e.refill() end')
      }

      scope.toggle = function (key) {
        scope.options[key] = !scope.options[key]
        lua('local e = rawget(_G, "fillableTrunk") if e then e.setOption("' + key + '", ' + scope.options[key] + ') end')
      }

      slider.addEventListener('input', function () {
        dragging = true
        var v = parseFloat(slider.value) / 100
        scope.$evalAsync(function () { scope.fill = v })
        sendFill(v)
      })
      slider.addEventListener('change', function () {
        dragging = false
        sendFill(parseFloat(slider.value) / 100)
        slider.blur() // give the keyboard back to the game
      })

      scope.$on('FillableTrunkState', function (event, data) {
        if (!data) return
        scope.$evalAsync(function () {
          if (Array.isArray(data.materials) && data.materials.length) scope.materials = data.materials
          scope.hasVehicle = data.hasVehicle !== false
          scope.reason = data.reason || null
          scope.mass = Number(data.mass) || 0
          scope.volume = Number(data.volume) || 0
          scope.source = data.source || ''
          scope.open = !!data.open
          scope.canRefill = !!data.canRefill
          if (data.options) scope.options = data.options
          if (!dragging && pendingFill === null && Date.now() - lastUserInput > ECHO_IGNORE) {
            scope.material = data.material || scope.material
            scope.fill = Number(data.fill) || 0
            slider.value = String(Math.round(scope.fill * 100))
          }
        })
      })

      scope.$on('VehicleFocusChanged', function () {
        lua('local e = rawget(_G, "fillableTrunk") if e then e.requestState() end')
      })

      slider.value = '0'
      lua('if not rawget(_G, "fillableTrunk") then setExtensionUnloadMode("fillableTrunk", "manual") extensions.load("fillableTrunk") end ' +
          'local e = rawget(_G, "fillableTrunk") if e then e.requestState() end')

      scope.$on('$destroy', function () {
        if (sendTimer) clearTimeout(sendTimer)
        if (pendingFill !== null) sendFillNow(pendingFill)
      })
    }
  }
}])
