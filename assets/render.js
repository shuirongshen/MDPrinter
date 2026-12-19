/* markdown -> HTML -> MathJax(SVG) 渲染胶水
   步骤：先把 $$...$$ 和 $...$ 挖出来换成占位符，交给 markdown-it 排版，
   排完把公式原样放回，最后让 MathJax 排版成矢量 SVG。 */
(function () {
  'use strict';
  window.__RJS_LOADED = true;

  try {
    var raw = window.__MD_SRC || '';
    var maths = [];
    var OPEN = '\u0001';
    var CLOSE = '\u0002';

    function stash(text) {
      maths.push(text);
      return OPEN + (maths.length - 1) + CLOSE;
    }

    var src = raw;

    // 1) 块级公式
    src = src.replace(/\$\$[\s\S]*?\$\$/g, function (m) { return stash(m); });
    src = src.replace(/\\\[[\s\S]*?\\\]/g, function (m) { return stash(m); });

    // 2) 行内公式
    src = src.replace(/\\\([\s\S]*?\\\)/g, function (m) { return stash(m); });
    src = src.replace(/(^|[^\\])\$(?!\$)([^$\n]+?)\$(?!\$)/g, function (m, pre, body) {
      if (!body || !body.replace(/\s/g, '')) { return m; }
      maths.push('$' + body + '$');
      return pre + OPEN + (maths.length - 1) + CLOSE;
    });

    // 3) markdown 渲染
    var md = window.markdownit({
      html: true,
      linkify: false,
      breaks: false,
      typographer: false,
      xhtmlOut: false
    });
    var html = md.render(src);

    // 4) 公式放回（公式里可能出现 < > &，先转义，否则会被当成 HTML 标签吃掉）
    function esc(s) {
      return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    }
    html = html.replace(/\u0001(\d+)\u0002/g, function (m, i) {
      return maths[+i] !== undefined ? esc(maths[+i]) : '';
    });

    var host = document.getElementById('content');
    host.innerHTML = html;

    // 5) MathJax 排版
    function finish() { window.__MD2PDF_READY = true; }
    if (window.MathJax && window.MathJax.typesetPromise) {
      window.MathJax.typesetPromise([host]).then(finish, finish);
    } else {
      finish();
    }
  } catch (err) {
    window.__RJS_ERROR = String(err) + (err && err.stack ? ' || ' + String(err.stack).split('\n').slice(0, 3).join(' >> ') : '');
  }
})();
