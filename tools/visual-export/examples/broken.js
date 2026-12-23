// A program that fails on start: the file must say so rather than stay empty.
onmessage = () => {
  throw new Error('broken on purpose');
};
