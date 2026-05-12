import { createContext, useContext, useState } from "react";

const AutocompleteContext = createContext({
  suggestions: [],
  setSuggestions: () => {},
});

export function AutocompleteProvider({ children }) {
  const [suggestions, setSuggestions] = useState([]);

  return (
    <AutocompleteContext.Provider value={{ suggestions, setSuggestions }}>
      {children}
    </AutocompleteContext.Provider>
  );
}

export function useAutocompleteSuggestions() {
  return useContext(AutocompleteContext);
}
