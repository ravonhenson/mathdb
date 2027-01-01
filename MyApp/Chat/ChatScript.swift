import Foundation

/// JavaScript that shows a conversation in the bundled KaTeX page (`katex.html`): one page
/// for all of it, so a long one stays light. Run `source` once after the page loads; it
/// defines `window.showChat(json)`, which takes every message (`ChatModel.Entry`) and
/// touches only those that changed.
///
/// Everything is escaped before any markup is added, and links aren't made, so nothing a
/// reply says can run or load anything.
nonisolated enum ChatScript {
    static let source = #"""
    (function () {
      if (window.showChat) { return; }
      const style = document.createElement('style');
      style.textContent = `
        :root { --fill: rgba(120, 120, 128, 0.14); --second: rgba(60, 60, 67, 0.68); --tint: #007aff; }
        @media (prefers-color-scheme: dark) { :root { --fill: rgba(120, 120, 128, 0.28); --second: rgba(235, 235, 245, 0.68); --tint: #0a84ff; } }
        body { font: -apple-system-body; line-height: 1.45; overflow-wrap: anywhere; }
        #math { display: none; }
        #chat { padding: 12px 16px 0; }
        .m { margin: 0 0 20px; }
        .me { margin-left: 12%; display: flex; flex-direction: column; align-items: flex-end; }
        .me .b { background: var(--fill); border-radius: 18px; padding: 9px 14px; white-space: pre-wrap; }
        .me img { display: block; max-width: 100%; max-height: 150px; border-radius: 12px; margin-bottom: 6px;
          background: #fff; border: 1px solid var(--fill); box-sizing: border-box; }
        .n { font: -apple-system-footnote; color: var(--second); margin-top: 4px; }
        .n:empty { display: none; }
        .act .b, .act .copy { display: none; }
        .act .n { display: inline-block; margin: 0; padding: 6px 12px; border-radius: 14px; background: var(--fill); }
        .b p { margin: 0 0 0.75em; } .b > :last-child { margin-bottom: 0; }
        .b ul, .b ol { margin: 0 0 0.75em; padding-left: 1.4em; } .b li { margin: 0.3em 0; }
        .b h4 { margin: 1.1em 0 0.4em; font-size: 1em; font-weight: 600; } .b > h4:first-child { margin-top: 0; }
        .b hr { border: 0; border-top: 1px solid var(--fill); margin: 1em 0; }
        .b code { font: 0.88em ui-monospace, Menlo, monospace; }
        .b pre { overflow-x: auto; background: var(--fill); border-radius: 10px; padding: 10px; white-space: pre; }
        .b .katex { font-size: 1.08em; overflow-wrap: normal; }
        .b .katex-display { margin: 0.6em 0 0.85em; overflow-x: auto; overflow-y: hidden; padding: 2px 0; }
        /* More to the side: it scrolls. */
        .b .wide { -webkit-mask-image: linear-gradient(to right, #000 calc(100% - 28px), transparent); }
        .b .wide.end { -webkit-mask-image: none; }
        .copy { font: -apple-system-footnote; font-weight: 500; color: var(--second); background: none; border: 0;
          margin: 0 0 -10px -10px; padding: 0 10px; min-width: 44px; min-height: 44px; text-align: left; }
        .copy:active { opacity: 0.4; }
        .bad { color: var(--second); font: 0.88em ui-monospace, Menlo, monospace; }
        .wait { color: var(--second); animation: wait 1.6s ease-in-out infinite; }
        @keyframes wait { 50% { opacity: 0.4; } }
        @media (prefers-reduced-motion: reduce) { .wait { animation: none; } }
      `;
      document.head.appendChild(style);
      const chat = document.createElement('div');
      chat.id = 'chat';
      chat.setAttribute('role', 'log');
      chat.setAttribute('aria-live', 'polite');
      document.body.appendChild(chat);
      // Room under a short answer, so its question can sit at the top.
      const room = document.createElement('div');
      document.body.appendChild(room);
      const scroller = document.scrollingElement;
      let asked = null;
      function makeRoom() {
        const turn = asked ? chat.getBoundingClientRect().bottom - asked.getBoundingClientRect().top : 0;
        room.style.height = (asked ? Math.max(0, window.innerHeight - turn - 14) : 0) + 'px';
      }
      // A displayed equation too wide for the column gets smaller, down to three quarters;
      // one that still doesn't fit scrolls, fading at the edge to show there's more.
      function fit(node) {
        for (const math of node.querySelectorAll('.katex-display')) {
          math.style.fontSize = '';
          if (math.scrollWidth > math.clientWidth) { math.style.fontSize = Math.max(0.75, 0.98 * math.clientWidth / math.scrollWidth) + 'em'; }
          math.classList.toggle('wide', math.scrollWidth > math.clientWidth + 1);
          math.onscroll = function () { math.classList.toggle('end', math.scrollLeft + math.clientWidth > math.scrollWidth - 4); };
        }
      }
      let width = window.innerWidth;
      window.addEventListener('resize', function () {
        if (window.innerWidth !== width) { width = window.innerWidth; fit(chat); }
        makeRoom();
      });

      function copyButton(text) {
        const button = document.createElement('button');
        button.className = 'copy';
        button.textContent = 'Copy';
        button.setAttribute('aria-label', 'Copy reply');
        button.onclick = function () {
          const field = document.createElement('textarea');
          field.value = text;
          field.readOnly = true;
          field.style.cssText = 'position:fixed;top:0;left:0;opacity:0';
          document.body.appendChild(field);
          field.select();
          field.setSelectionRange(0, text.length);
          const copied = document.execCommand('copy');
          field.remove();
          button.textContent = copied ? 'Copied' : 'Couldn\u2019t copy';
          button.setAttribute('aria-label', button.textContent);
          setTimeout(function () { button.textContent = 'Copy'; button.setAttribute('aria-label', 'Copy reply'); }, 2000);
        };
        return button;
      }

      function escapeHTML(text) {
        return text.replace(/[&<>"]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; });
      }

      function toHTML(text, streaming) {
        const kept = [];
        // Finished pieces wait out the Markdown as marks made of characters no reply has.
        function keep(html, block) {
          kept.push(html);
          const mark = '\uE000' + (kept.length - 1) + '\uE001';
          return block ? '\n\n' + mark + '\n\n' : mark;
        }
        function math(latex, display) {
          try {
            return keep(katex.renderToString(latex.trim(), { displayMode: display, throwOnError: true, strict: 'ignore', trust: false }), display);
          } catch (e) {
            return keep('<span class="bad">' + escapeHTML(latex.trim()) + '</span>', display);
          }
        }
        text = text.replace(/[\uE000\uE001]/g, '');
        if (streaming) {
          // An equation still being written shows once it's whole.
          if ((text.match(/\$\$/g) || []).length % 2) { text = text.slice(0, text.lastIndexOf('$$')); }
        }
        text = text
          .replace(/```[^\n]*\n([\s\S]*?)(?:```|$)/g, function (_, code) { return keep('<pre><code>' + escapeHTML(code) + '</code></pre>', true); })
          .replace(/`([^`\n]+)`/g, function (_, code) { return keep('<code>' + escapeHTML(code) + '</code>'); })
          .replace(/\$\$([\s\S]+?)\$\$/g, function (_, latex) { return math(latex, true); })
          .replace(/\\\[([\s\S]+?)\\\]/g, function (_, latex) { return math(latex, true); })
          .replace(/\\\(([\s\S]+?)\\\)/g, function (_, latex) { return math(latex, false); })
          // As in Pandoc: no space inside the dollars, no digit after, so prices stay prices.
          .replace(/(^|[^\\$])\$(?!\s)((?:\\.|[^$\\\n])+?)\$(?!\d)/g, function (all, before, latex) {
            return /\s$/.test(latex) ? all : before + math(latex, false);
          })
          .replace(/\\\$/g, '$');

        function inline(line) {
          return escapeHTML(line)
            .replace(/\*\*(?=\S)([\s\S]+?)\*\*/g, '<strong>$1</strong>')
            .replace(/(^|[^*\w])\*(?=\S)([^*]+?)\*(?!\w)/g, '$1<em>$2</em>');
        }
        let html = '', paragraph = [], list = null;
        function endParagraph() {
          if (!paragraph.length) { return; }
          const body = paragraph.join('<br>');
          html += /^\uE000\d+\uE001$/.test(body) ? body : '<p>' + body + '</p>';
          paragraph = [];
        }
        function endList() { if (list) { html += '</' + list + '>'; list = null; } }
        for (const line of text.split('\n')) {
          const item = /^\s*(?:([-*•])|(\d+)[.)])\s+(.*)$/.exec(line);
          const heading = /^#{1,6}\s+(.*)$/.exec(line);
          if (item) {
            endParagraph();
            const kind = item[1] ? 'ul' : 'ol';
            if (list !== kind) { endList(); html += kind === 'ol' ? '<ol start="' + item[2] + '">' : '<ul>'; list = kind; }
            html += '<li>' + inline(item[3]) + '</li>';
          } else if (!line.trim()) {
            endParagraph();
          } else if (/^\s*([-*_])(\s*\1){2,}\s*$/.test(line)) {
            endParagraph(); endList();
            html += '<hr>';
          } else if (heading) {
            endParagraph(); endList();
            html += '<h4>' + inline(heading[1]) + '</h4>';
          } else {
            endList();
            paragraph.push(inline(line));
          }
        }
        endParagraph(); endList();
        return html.replace(/\uE000(\d+)\uE001/g, function (_, i) { return kept[i]; });
      }

      const shown = new Map();
      const pictures = new Map();
      window.addChatPicture = function (id, url) { pictures.set(id, url); };
      window.showChat = function (json) {
        const entries = JSON.parse(json);
        const ids = new Set(entries.map(function (e) { return e.id; }));
        // A finished reply takes over the one that was being written, so nothing jumps.
        const last = entries[entries.length - 1];
        if (last && last.isFromClaude && !last.isAction && !shown.has(last.id) && shown.has('reply') && !ids.has('reply')) {
          shown.set(last.id, shown.get('reply'));
          shown.delete('reply');
        }
        const place = scroller.scrollTop;
        for (const [id, old] of shown) { if (!ids.has(id)) { old.node.remove(); shown.delete(id); } }
        let newQuestion = false;
        for (const entry of entries) {
          const key = JSON.stringify(entry);
          let old = shown.get(entry.id);
          if (old && old.key === key) { continue; }
          if (!old) {
            const node = document.createElement('div');
            node.className = entry.isAction ? 'm act' : entry.isFromClaude ? 'm claude' : 'm me';
            node.innerHTML = '<div class="b"></div><div class="n"></div>';
            if (pictures.has(entry.id)) {
              const image = document.createElement('img');
              image.src = pictures.get(entry.id);
              image.alt = 'The part of the page asked about';
              image.onload = makeRoom;
              node.prepend(image);
            }
            chat.appendChild(node);
            old = { node: node };
            shown.set(entry.id, old);
            if (!entry.isFromClaude) { newQuestion = true; }
          }
          old.key = key;
          const body = old.node.querySelector('.b');
          if (!entry.isFromClaude) { body.textContent = entry.text; }
          else if (entry.isAction) { body.textContent = ''; }
          else if (!entry.text) { body.innerHTML = '<span class="wait">Thinking\u2026</span>'; }
          else { body.innerHTML = toHTML(entry.text, entry.isStreaming); fit(body); }
          old.node.querySelector('.n').textContent = entry.note;
          if (entry.isFromClaude && !entry.isAction && !entry.isStreaming && !old.node.querySelector('.copy')) { old.node.appendChild(copyButton(entry.text)); }
        }
        // A step Claude finished goes above the reply still being written.
        entries.forEach(function (entry, i) {
          const node = shown.get(entry.id).node;
          if (chat.children[i] !== node) { chat.insertBefore(node, chat.children[i] || null); }
        });
        const questions = chat.querySelectorAll('.me');
        asked = questions.length ? questions[questions.length - 1] : null;
        makeRoom();
        // The latest question goes to the top and the answer grows under it. Nothing moves
        // after that, so it can be read from its start while it's still coming.
        // (Measuring while messages change can move it, so it's put back first.)
        scroller.scrollTop = place;
        if (newQuestion && asked) { scroller.scrollTop += asked.getBoundingClientRect().top - 12; }
      };
    })();
    """#
}
