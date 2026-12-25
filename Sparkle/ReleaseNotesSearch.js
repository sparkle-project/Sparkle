function sparkleClearHighlights() {
  document.querySelectorAll('mark.sparkle-search-highlight').forEach(function (highlight) {
    var parent = highlight.parentNode;
    parent.replaceChild(new Text(highlight.textContent), highlight);
    parent.normalize();
  });
}

function sparkleSearchAndHighlight(text) {
  sparkleClearHighlights();

  if (text.length === 0) {
    return;
  }

  var pattern = new RegExp(text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'gi');

  var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  var textNodes = [];
  var node;

  while ((node = walker.nextNode()) !== null) {
    if (node.nodeValue && node.nodeValue.length > 0) {
      textNodes.push(node);
    }
  }

  var firstMatch = null;

  textNodes.forEach(function (textNode) {
    var source = textNode.nodeValue;
    var parent = textNode.parentNode;
    var fragment = document.createDocumentFragment();
    var lastIndex = 0;
    var match;

    pattern.lastIndex = 0;

    while ((match = pattern.exec(source)) !== null) {
      if (match[0].length === 0) {
        pattern.lastIndex++;
        continue;
      }

      if (match.index > lastIndex) {
        fragment.appendChild(new Text(source.slice(lastIndex, match.index)));
      }

      var mark = document.createElement('mark');
      mark.className = 'sparkle-search-highlight';
      mark.textContent = match[0];
      fragment.appendChild(mark);

      lastIndex = match.index + match[0].length;

      if (firstMatch === null) {
        firstMatch = mark;
      }
    }

    if (lastIndex < source.length) {
      fragment.appendChild(new Text(source.slice(lastIndex)));
    }

    parent.replaceChild(fragment, textNode);
  });

  if (firstMatch !== null) {
    firstMatch.scrollIntoView({ behavior: 'instant', block: 'center' });
  }
}
