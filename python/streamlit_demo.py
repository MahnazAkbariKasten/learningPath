import streamlit as st

st.title("learningPath Catalog")
domain = st.selectbox("Domain", ["Data/AI", "DevOps", "PM", "UX"])
st.write(f"Showing resources for {domain}")