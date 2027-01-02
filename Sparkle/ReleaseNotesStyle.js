var style = document.createElement('style');
style.innerHTML = '%@';

var head = document.head;

if (head.firstChild) {
  document.head.insertBefore(style, document.head.firstChild);
} else {
  document.head.appendChild(style);
}
